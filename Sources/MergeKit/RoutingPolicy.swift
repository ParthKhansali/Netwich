import Foundation

/// High-level operating mode for how Netwich distributes outbound connections.
public enum AggregationMode: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Balance every new flow across all healthy links weighted by measured speed.
    case stack
    /// Keep all traffic on the best primary link; switch to backup only when it degrades or drops.
    case failover
    /// Pin each domain to one link for the sticky TTL so banking/login sessions never bounce IPs,
    /// while different hosts and parallel downloads still use every link.
    case sticky
    /// Avoid metered links unless every unmetered link is down.
    case dataSaver

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .stack: return "Smart Stack"
        case .failover: return "Failover"
        case .sticky: return "Sticky"
        case .dataSaver: return "Data Saver"
        }
    }

    public var shortTitle: String {
        switch self {
        case .stack: return "Stack"
        case .failover: return "Failover"
        case .sticky: return "Sticky"
        case .dataSaver: return "Saver"
        }
    }

    public var symbolName: String {
        switch self {
        case .stack: return "square.stack.3d.up.fill"
        case .failover: return "arrow.triangle.branch"
        case .sticky: return "pin.fill"
        case .dataSaver: return "leaf.fill"
        }
    }

    public var detail: String {
        switch self {
        case .stack:
            return "Spread flows across every active link for maximum combined speed."
        case .failover:
            return "Stay on your primary link and switch instantly if it drops or stalls."
        case .sticky:
            return "Keep each site on one IP so logins and payments stay stable while stacking downloads."
        case .dataSaver:
            return "Keep traffic off metered hotspots unless your main connection goes down."
        }
    }
}

public enum RuleAction: String, Codable, Sendable, Equatable, CaseIterable, Identifiable {
    case direct
    case primary
    case stack
    case block

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .direct: return "Direct"
        case .primary: return "Primary link"
        case .stack: return "Stack all"
        case .block: return "Block"
        }
    }

    public var symbolName: String {
        switch self {
        case .direct: return "arrow.uturn.right"
        case .primary: return "pin.fill"
        case .stack: return "square.stack.3d.up"
        case .block: return "nosign"
        }
    }
}

public struct DomainRule: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    /// Pattern such as `*.hdfcbank.com`, `zoom.us`, `localhost`, or `192.168.*`.
    public var pattern: String
    public var action: RuleAction
    public var isEnabled: Bool
    /// Optional explicit interface name override (e.g. `en0`). Takes precedence over `action` when set.
    public var pinnedInterface: String?
    public var note: String?

    public init(
        id: UUID = UUID(),
        pattern: String,
        action: RuleAction,
        isEnabled: Bool = true,
        pinnedInterface: String? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.pattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.action = action
        self.isEnabled = isEnabled
        self.pinnedInterface = pinnedInterface
        self.note = note
    }

    public func matches(host: String) -> Bool {
        guard isEnabled else { return false }
        let normalizedHost = Self.stripPortAndBrackets(host).lowercased()
        let pat = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !pat.isEmpty else { return false }

        if pat == normalizedHost {
            return true
        }
        if pat.hasPrefix("*.") {
            let suffix = String(pat.dropFirst(2))
            return normalizedHost == suffix || normalizedHost.hasSuffix("." + suffix)
        }
        if pat.hasSuffix(".*") {
            let prefix = String(pat.dropLast(1))
            return normalizedHost.hasPrefix(prefix)
        }
        if pat.contains("*") {
            let escaped = NSRegularExpression.escapedPattern(for: pat).replacingOccurrences(of: "\\*", with: ".*")
            return normalizedHost.range(of: "^\(escaped)$", options: .regularExpression) != nil
        }
        // Bare domain also matches subdomains (e.g. `hdfcbank.com` matches `netbanking.hdfcbank.com`).
        if !normalizedHost.contains(":") && pat.contains(".") && !pat.allSatisfy({ $0.isNumber || $0 == "." }) {
            return normalizedHost.hasSuffix("." + pat)
        }
        return false
    }

    private static func stripPortAndBrackets(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("[") && text.hasSuffix("]") {
            text = String(text.dropFirst().dropLast())
        }
        return text
    }
}

public enum RulePreset: String, CaseIterable, Identifiable, Sendable {
    case indiaBanking
    case videoCalls
    case softwareUpdates
    case localDev

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .indiaBanking: return "Indian Banking & UPI"
        case .videoCalls: return "Video & Voice Calls"
        case .softwareUpdates: return "Pause OS Updates"
        case .localDev: return "Local & LAN Direct"
        }
    }

    public var subtitle: String {
        switch self {
        case .indiaBanking: return "Pin HDFC, ICICI, SBI, Axis, Kotak, Razorpay, Paytm & IRCTC to one link so sessions never expire."
        case .videoCalls: return "Keep Zoom, Meet, Teams, Webex & Discord on your primary connection to avoid jitter."
        case .softwareUpdates: return "Block heavy macOS/Windows background update hosts while tethered on mobile data."
        case .localDev: return "Route localhost, *.local, and private RFC1918 networks straight through the OS."
        }
    }

    public var rules: [DomainRule] {
        switch self {
        case .indiaBanking:
            return [
                DomainRule(pattern: "*.hdfcbank.com", action: .primary, note: "HDFC NetBanking"),
                DomainRule(pattern: "*.icicibank.com", action: .primary, note: "ICICI NetBanking"),
                DomainRule(pattern: "*.onlinesbi.sbi", action: .primary, note: "SBI NetBanking"),
                DomainRule(pattern: "*.sbi.co.in", action: .primary, note: "SBI Portal"),
                DomainRule(pattern: "*.axisbank.com", action: .primary, note: "Axis Bank"),
                DomainRule(pattern: "*.kotak.com", action: .primary, note: "Kotak Mahindra"),
                DomainRule(pattern: "*.razorpay.com", action: .primary, note: "Razorpay Checkout"),
                DomainRule(pattern: "*.paytm.com", action: .primary, note: "Paytm"),
                DomainRule(pattern: "*.phonepe.com", action: .primary, note: "PhonePe"),
                DomainRule(pattern: "*.irctc.co.in", action: .primary, note: "IRCTC Booking")
            ]
        case .videoCalls:
            return [
                DomainRule(pattern: "*.zoom.us", action: .primary, note: "Zoom"),
                DomainRule(pattern: "meet.google.com", action: .primary, note: "Google Meet"),
                DomainRule(pattern: "*.teams.microsoft.com", action: .primary, note: "Microsoft Teams"),
                DomainRule(pattern: "*.webex.com", action: .primary, note: "Webex"),
                DomainRule(pattern: "*.discord.com", action: .primary, note: "Discord"),
                DomainRule(pattern: "*.whatsapp.com", action: .primary, note: "WhatsApp Web")
            ]
        case .softwareUpdates:
            return [
                DomainRule(pattern: "swcdn.apple.com", action: .block, note: "macOS Updates"),
                DomainRule(pattern: "updates-http.cdn-apple.com", action: .block, note: "Apple Software Updates"),
                DomainRule(pattern: "mesu.apple.com", action: .block, note: "Apple Asset Updates")
            ]
        case .localDev:
            return [
                DomainRule(pattern: "localhost", action: .direct, note: "Localhost"),
                DomainRule(pattern: "*.local", action: .direct, note: "mDNS / Bonjour"),
                DomainRule(pattern: "192.168.*", action: .direct, note: "Home LAN"),
                DomainRule(pattern: "10.*", action: .direct, note: "Private LAN"),
                DomainRule(pattern: "127.*", action: .direct, note: "Loopback")
            ]
        }
    }
}

public enum RouteDecision: Sendable, Equatable {
    case direct
    case block
    case stack
    case primary
    case pin(LinkID)
}

/// Thread-safe routing engine that combines the active operating mode, custom domain rules,
/// private LAN bypass detection, and a TTL-bounded sticky host affinity table.
public final class RoutingPolicy: @unchecked Sendable {
    public static let defaultBypassDomains: [String] = [
        "localhost",
        "127.0.0.1",
        "::1",
        "*.local",
        "10.0.0.0/8",
        "172.16.0.0/12",
        "192.168.0.0/16",
        "169.254.0.0/16",
        "captive.apple.com"
    ]

    private struct StickyEntry {
        var link: LinkID
        var expiresAt: Date
    }

    private let lock = NSLock()
    private var modeStorage: AggregationMode
    private var rulesStorage: [DomainRule]
    private var stickyTTL: TimeInterval
    private var stickyTable: [String: StickyEntry] = [:]
    private let maxStickyEntries = 2048
    private let now: () -> Date

    public init(
        mode: AggregationMode = .stack,
        rules: [DomainRule] = RulePreset.localDev.rules + RulePreset.indiaBanking.rules,
        stickyTTL: TimeInterval = 600,
        now: @escaping () -> Date = Date.init
    ) {
        self.modeStorage = mode
        self.rulesStorage = rules
        self.stickyTTL = stickyTTL
        self.now = now
    }

    public var mode: AggregationMode {
        get {
            lock.lock()
            defer { lock.unlock() }
            return modeStorage
        }
        set {
            lock.lock()
            modeStorage = newValue
            if newValue != .sticky {
                stickyTable.removeAll()
            }
            lock.unlock()
        }
    }

    public var rules: [DomainRule] {
        get {
            lock.lock()
            defer { lock.unlock() }
            return rulesStorage
        }
        set {
            lock.lock()
            rulesStorage = newValue
            lock.unlock()
        }
    }

    public func addRule(_ rule: DomainRule) {
        lock.lock()
        rulesStorage.append(rule)
        lock.unlock()
    }

    public func applyPreset(_ preset: RulePreset) {
        lock.lock()
        let existingPatterns = Set(rulesStorage.map(\.pattern))
        for rule in preset.rules where !existingPatterns.contains(rule.pattern) {
            rulesStorage.append(rule)
        }
        lock.unlock()
    }

    /// Evaluates what Netwich should do for `host`.
    public func evaluate(host: String) -> (decision: RouteDecision, matchedRule: String?) {
        let lower = host.lowercased()
        if Self.isLocalOrPrivate(lower) {
            return (.direct, "Local/LAN bypass")
        }

        lock.lock()
        let activeRules = rulesStorage
        let currentMode = modeStorage
        lock.unlock()

        for rule in activeRules where rule.matches(host: lower) {
            if let pinned = rule.pinnedInterface, !pinned.isEmpty {
                return (.pin(LinkID(pinned)), rule.note ?? rule.pattern)
            }
            switch rule.action {
            case .direct: return (.direct, rule.note ?? rule.pattern)
            case .block: return (.block, rule.note ?? rule.pattern)
            case .primary: return (.primary, rule.note ?? rule.pattern)
            case .stack: return (.stack, rule.note ?? rule.pattern)
            }
        }

        switch currentMode {
        case .stack, .dataSaver:
            return (.stack, nil)
        case .failover:
            return (.primary, nil)
        case .sticky:
            if let sticky = stickyLink(for: lower) {
                return (.pin(sticky), "Sticky host")
            }
            return (.stack, nil)
        }
    }

    public func stickyLink(for host: String) -> LinkID? {
        let key = Self.stickyKey(for: host)
        let currentTime = now()
        lock.lock()
        defer { lock.unlock() }
        guard let entry = stickyTable[key] else { return nil }
        if currentTime >= entry.expiresAt {
            stickyTable.removeValue(forKey: key)
            return nil
        }
        return entry.link
    }

    public func recordSticky(host: String, link: LinkID) {
        lock.lock()
        defer { lock.unlock() }
        guard modeStorage == .sticky else { return }
        if stickyTable.count >= maxStickyEntries {
            let cutoff = now()
            stickyTable = stickyTable.filter { $0.value.expiresAt > cutoff }
            if stickyTable.count >= maxStickyEntries, let first = stickyTable.keys.first {
                stickyTable.removeValue(forKey: first)
            }
        }
        stickyTable[Self.stickyKey(for: host)] = StickyEntry(link: link, expiresAt: now().addingTimeInterval(stickyTTL))
    }

    public func clearSticky(link: LinkID? = nil) {
        lock.lock()
        if let link {
            stickyTable = stickyTable.filter { $0.value.link != link }
        } else {
            stickyTable.removeAll()
        }
        lock.unlock()
    }

    /// Groups subdomains loosely by eTLD+1 fallback so `api.hdfc.com` and `www.hdfc.com` share stickiness.
    static func stickyKey(for host: String) -> String {
        let lowered = host.lowercased()
        let parts = lowered.split(separator: ".")
        guard parts.count >= 3 else { return lowered }
        // Handle common 2-level public suffixes (e.g. .co.in, .co.uk, .com.au)
        let lastTwo = "\(parts[parts.count - 2]).\(parts[parts.count - 1])"
        let multiSuffix: Set<String> = ["co.in", "net.in", "org.in", "gov.in", "ac.in", "co.uk", "org.uk", "com.au", "co.jp"]
        if multiSuffix.contains(lastTwo), parts.count >= 3 {
            return parts.suffix(3).joined(separator: ".")
        }
        return parts.suffix(2).joined(separator: ".")
    }

    /// Detects loopback, link-local, RFC1918 IPv4, and unique-local IPv6 addresses.
    public static func isLocalOrPrivate(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h == "::1" || h.hasSuffix(".local") || h == "captive.apple.com" {
            return true
        }
        if h.hasPrefix("fe80:") || h.hasPrefix("fc") || h.hasPrefix("fd") {
            return true
        }
        let octets = h.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else {
            return false
        }
        let (a, b) = (octets[0], octets[1])
        if a == 127 || a == 10 || a == 0 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 169 && b == 254 { return true }
        if a >= 224 { return true } // multicast / reserved
        return false
    }
}
