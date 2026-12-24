import Foundation

/// Weighted least-flows scheduler with role-aware failover, latency tracking,
/// and metered-cap protection.
///
/// Synchronous and lock-guarded because it runs in the flow-accept path, where an
/// `await` would let flows pile up.
public final class Scheduler: @unchecked Sendable {
    public struct Config: Sendable {
        public var floorWeightMbps: Double = 25
        public var degradedDivisor: Double = 2
        public var failureCooldown: TimeInterval = 10
        public var failuresToDown: Int = 3
        public var ewmaAlpha: Double = 0.3
        /// 0 means unlimited.
        public var maxFlowsPerLink: Int = 0

        public init() {}
    }

    private struct Entry {
        var candidate: LinkCandidate
        var busyV4: Int = 0
        var busyV6: Int = 0
        var measuredMbps: Double = 0
        var rttMs: Double = 0
        var tier: HealthTier = .up
        var failures: Int = 0
        var cooldownUntil: Date = .distantPast
        var bytesIn: UInt64 = 0
        var bytesOut: UInt64 = 0
        var flows: Int = 0
        var lastError: String?

        func busy(_ family: AddressFamily) -> Int {
            family == .v4 ? busyV4 : busyV6
        }

        mutating func addBusy(_ family: AddressFamily, _ delta: Int) {
            if family == .v4 {
                busyV4 = max(0, busyV4 + delta)
            } else {
                busyV6 = max(0, busyV6 + delta)
            }
        }

        func supports(_ family: AddressFamily) -> Bool {
            family == .v4 ? candidate.supportsV4 : candidate.supportsV6
        }

        var isUsableRole: Bool {
            candidate.isEnabled && candidate.role != .disabled
        }
    }

    public let config: Config

    private let lock = NSLock()
    private var entries: [LinkID: Entry] = [:]
    private let now: () -> Date

    public init(config: Config = Config(), now: @escaping () -> Date = Date.init) {
        self.config = config
        self.now = now
    }

    // MARK: - Configuration

    /// Replaces the link set, preserving counters and health for links that persist.
    public func setCandidates(_ candidates: [LinkCandidate]) {
        lock.lock()
        defer { lock.unlock() }
        var next: [LinkID: Entry] = [:]
        next.reserveCapacity(candidates.count)
        for candidate in candidates {
            if var existing = entries[candidate.id] {
                existing.candidate = candidate
                next[candidate.id] = existing
            } else {
                next[candidate.id] = Entry(candidate: candidate)
            }
        }
        entries = next
    }

    public func setEnabled(_ id: LinkID, _ enabled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        entries[id]?.candidate.isEnabled = enabled
    }

    public func setRole(_ id: LinkID, _ role: LinkRole) {
        lock.lock()
        defer { lock.unlock() }
        entries[id]?.candidate.role = role
        if role == .disabled {
            entries[id]?.candidate.isEnabled = false
        } else {
            entries[id]?.candidate.isEnabled = true
        }
    }

    public func setCapped(_ id: LinkID, _ capped: Bool) {
        lock.lock()
        defer { lock.unlock() }
        entries[id]?.candidate.isCapped = capped
    }

    public func setMetered(_ id: LinkID, _ metered: Bool) {
        lock.lock()
        defer { lock.unlock() }
        entries[id]?.candidate.isMetered = metered
    }

    public func setManualWeight(_ id: LinkID, _ mbps: Double?) {
        lock.lock()
        defer { lock.unlock() }
        entries[id]?.candidate.manualWeightMbps = mbps
    }

    // MARK: - Scheduling

    /// Returns a link and marks one flow busy on it, or nil when nothing is usable.
    public func acquire(_ family: AddressFamily) -> LinkID? {
        acquire(family, avoiding: [], mode: .stack)
    }

    public func acquire(_ family: AddressFamily, avoiding excluded: Set<LinkID>) -> LinkID? {
        acquire(family, avoiding: excluded, mode: .stack)
    }

    public func acquire(
        _ family: AddressFamily,
        avoiding excluded: Set<LinkID>,
        mode: AggregationMode
    ) -> LinkID? {
        lock.lock()
        defer { lock.unlock() }

        let time = now()
        reviveExpiredLocked(at: time)

        let keys = entries.keys.sorted()
        guard !keys.isEmpty else { return nil }

        // Build eligible pool filtered by health, family, cap, and role.
        let baseEligible = keys.filter { id in
            guard let entry = entries[id] else { return false }
            guard entry.isUsableRole, !excluded.contains(id) else { return false }
            guard entry.tier > .down, time >= entry.cooldownUntil else { return false }
            guard entry.supports(family) else { return false }
            if config.maxFlowsPerLink > 0, entry.busy(family) >= config.maxFlowsPerLink { return false }
            return weightLocked(entry) > 0
        }
        guard !baseEligible.isEmpty else { return nil }

        // Respect daily data caps unless every other link is unavailable.
        let uncapped = baseEligible.filter { !(entries[$0]?.candidate.isCapped ?? false) }
        let capFiltered = uncapped.isEmpty ? baseEligible : uncapped

        // Apply role / mode selection tiers.
        let pool: [LinkID]
        switch mode {
        case .failover:
            pool = preferredPrimaryPool(from: capFiltered)
        case .dataSaver:
            let unmetered = capFiltered.filter { !(entries[$0]?.candidate.isMetered ?? false) }
            pool = preferredPrimaryPool(from: unmetered.isEmpty ? capFiltered : unmetered)
        case .stack, .sticky:
            let activeRoles = capFiltered.filter { entries[$0]?.candidate.role != .backup }
            pool = activeRoles.isEmpty ? capFiltered : activeRoles
        }

        return pickBestLocked(from: pool, family: family)
    }

    /// Acquires the single preferred primary link for failover or pinned domain rules.
    public func acquirePrimary(_ family: AddressFamily, avoiding excluded: Set<LinkID> = []) -> LinkID? {
        acquire(family, avoiding: excluded, mode: .failover)
    }

    /// Marks one flow busy on a specific link (used by sticky rules and chunk pinning)
    /// so subsequent `release()` stays strictly balanced.
    public func acquireSpecific(_ id: LinkID, family: AddressFamily) -> LinkID? {
        lock.lock()
        defer { lock.unlock() }
        let time = now()
        reviveExpiredLocked(at: time)
        guard var entry = entries[id] else { return nil }
        guard entry.isUsableRole, entry.tier > .down, !entry.candidate.isCapped else { return nil }
        guard entry.supports(family) else { return nil }
        if config.maxFlowsPerLink > 0, entry.busy(family) >= config.maxFlowsPerLink { return nil }
        entry.addBusy(family, 1)
        entry.flows += 1
        entries[id] = entry
        return id
    }

    /// Releases a flow and feeds its observed bytes back into the link weight.
    public func release(
        _ id: LinkID,
        family: AddressFamily,
        bytesIn: UInt64 = 0,
        bytesOut: UInt64 = 0,
        elapsed: TimeInterval = 0,
        succeeded: Bool = true,
        error: String? = nil
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[id] else { return }
        entry.addBusy(family, -1)
        entry.flows = max(0, entry.flows - 1)
        entry.bytesIn &+= bytesIn
        entry.bytesOut &+= bytesOut

        if elapsed > 0.01 {
            let mbps = Double(bytesIn &+ bytesOut) * 8 / elapsed / 1_000_000
            entry.measuredMbps = entry.measuredMbps == 0
                ? mbps
                : (config.ewmaAlpha * mbps + (1 - config.ewmaAlpha) * entry.measuredMbps)
        }

        if succeeded {
            entry.failures = 0
            entry.tier = .up
            entry.cooldownUntil = .distantPast
            entry.lastError = nil
        } else {
            if let error { entry.lastError = error }
            recordFailureLocked(&entry, at: now())
        }
        entries[id] = entry
    }

    /// Feeds live mid-flight byte totals into the link counters without changing flow count.
    public func addBytes(_ id: LinkID, bytesIn: UInt64, bytesOut: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[id] else { return }
        entry.bytesIn &+= bytesIn
        entry.bytesOut &+= bytesOut
        entries[id] = entry
    }

    /// Updates EWMA throughput from a completed flow whose bytes were already flushed live.
    public func recordThroughput(_ id: LinkID, totalBytes: UInt64, elapsed: TimeInterval) {
        guard totalBytes > 0, elapsed > 0.01 else { return }
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[id] else { return }
        let mbps = Double(totalBytes) * 8 / elapsed / 1_000_000
        entry.measuredMbps = entry.measuredMbps == 0
            ? mbps
            : (config.ewmaAlpha * mbps + (1 - config.ewmaAlpha) * entry.measuredMbps)
        entries[id] = entry
    }

    /// Records a health probe outcome for a link.
    public func probeResult(_ id: LinkID, ok: Bool, rttMs: Double? = nil, error: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[id] else { return }
        if ok {
            entry.failures = 0
            entry.tier = .up
            entry.cooldownUntil = .distantPast
            entry.lastError = nil
            if let rttMs, rttMs > 0 {
                entry.rttMs = entry.rttMs == 0 ? rttMs : (0.3 * rttMs + 0.7 * entry.rttMs)
            }
        } else {
            if let error { entry.lastError = error }
            recordFailureLocked(&entry, at: now())
        }
        entries[id] = entry
    }

    // MARK: - Inspection

    public func snapshot() -> [LinkSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        return entries.keys.sorted().compactMap { id in
            guard let entry = entries[id] else { return nil }
            return LinkSnapshot(
                id: id,
                kind: entry.candidate.kind,
                tier: entry.tier,
                busyV4: entry.busyV4,
                busyV6: entry.busyV6,
                measuredMbps: entry.measuredMbps,
                weightMbps: weightLocked(entry),
                bytesIn: entry.bytesIn,
                bytesOut: entry.bytesOut,
                flows: entry.flows,
                supportsV4: entry.candidate.supportsV4,
                supportsV6: entry.candidate.supportsV6,
                isEnabled: entry.candidate.isEnabled,
                rttMs: entry.rttMs,
                role: entry.candidate.role,
                isMetered: entry.candidate.isMetered,
                isCapped: entry.candidate.isCapped,
                lastError: entry.lastError
            )
        }
    }

    public func activeFlowCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.values.reduce(0) { $0 + $1.flows }
    }

    public func tier(_ id: LinkID) -> HealthTier? {
        lock.lock()
        defer { lock.unlock() }
        return entries[id]?.tier
    }

    public func rttMs(_ id: LinkID) -> Double {
        lock.lock()
        defer { lock.unlock() }
        return entries[id]?.rttMs ?? 0
    }

    // MARK: - Internals

    private func reviveExpiredLocked(at time: Date) {
        for (id, entry) in entries where entry.tier == .down && time >= entry.cooldownUntil {
            entries[id]?.tier = .degraded
        }
    }

    private func preferredPrimaryPool(from eligible: [LinkID]) -> [LinkID] {
        // Explicit primary role wins; next non-backup healthy links; last backups.
        let explicit = eligible.filter { entries[$0]?.candidate.role == .primary }
        if !explicit.isEmpty {
            return pickSinglePreferred(from: explicit)
        }
        let nonBackup = eligible.filter { entries[$0]?.candidate.role != .backup }
        if !nonBackup.isEmpty {
            return pickSinglePreferred(from: nonBackup)
        }
        return pickSinglePreferred(from: eligible)
    }

    /// Chooses one best link deterministically (health tier, then unmetered, then lowest RTT, then name).
    private func pickSinglePreferred(from pool: [LinkID]) -> [LinkID] {
        guard let best = pool.min(by: { a, b in
            guard let ea = entries[a], let eb = entries[b] else { return a < b }
            if ea.tier != eb.tier { return ea.tier > eb.tier }
            if ea.candidate.isMetered != eb.candidate.isMetered { return !ea.candidate.isMetered }
            if ea.rttMs > 0 && eb.rttMs > 0 && abs(ea.rttMs - eb.rttMs) > 5 {
                return ea.rttMs < eb.rttMs
            }
            return a < b
        }) else { return pool }
        return [best]
    }

    private func pickBestLocked(from pool: [LinkID], family: AddressFamily) -> LinkID? {
        guard !pool.isEmpty else { return nil }
        let startOffset = Int.random(in: 0..<pool.count)
        var bestID: LinkID?
        var bestScore = Double.infinity

        for i in 0..<pool.count {
            let id = pool[(startOffset + i) % pool.count]
            guard let entry = entries[id] else { continue }
            let weight = weightLocked(entry)
            guard weight > 0 else { continue }
            let score = Double(entry.busy(family) + 1) / weight
            if score < bestScore {
                bestScore = score
                bestID = id
            }
        }

        guard let chosen = bestID else { return nil }
        entries[chosen]?.addBusy(family, 1)
        entries[chosen]?.flows += 1
        return chosen
    }

    private func weightLocked(_ entry: Entry) -> Double {
        guard entry.isUsableRole, entry.tier > .down else { return 0 }
        let base = entry.candidate.manualWeightMbps ?? max(config.floorWeightMbps, entry.measuredMbps)
        let adjusted = entry.tier == .degraded ? base / config.degradedDivisor : base
        return max(0, adjusted)
    }

    private func recordFailureLocked(_ entry: inout Entry, at time: Date) {
        entry.failures += 1
        if entry.failures >= config.failuresToDown {
            entry.tier = .down
            entry.cooldownUntil = time.addingTimeInterval(config.failureCooldown)
        } else {
            entry.tier = .degraded
        }
    }
}
