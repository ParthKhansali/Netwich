import Foundation

/// Tracks daily RX/TX usage per physical interface, enforces optional mobile-data caps,
/// and keeps a 7-day rolling ledger on disk.
public final class DataUsageTracker: @unchecked Sendable {
    public struct DailyBucket: Codable, Sendable, Equatable {
        public var day: String
        public var bytesByLink: [String: UInt64]

        public var totalBytes: UInt64 {
            bytesByLink.values.reduce(0, &+)
        }

        public init(day: String, bytesByLink: [String: UInt64] = [:]) {
            self.day = day
            self.bytesByLink = bytesByLink
        }
    }

    public struct LinkCapConfig: Codable, Sendable, Equatable {
        public var isMetered: Bool
        /// Daily cap in megabytes; `0` means unlimited (alert-free).
        public var dailyCapMB: Int

        public init(isMetered: Bool = false, dailyCapMB: Int = 0) {
            self.isMetered = isMetered
            self.dailyCapMB = max(0, dailyCapMB)
        }

        public var dailyCapBytes: UInt64 {
            UInt64(max(0, dailyCapMB)) &* 1_000_000
        }
    }

    private struct Storage: Codable, Sendable {
        var version: Int = 1
        var buckets: [DailyBucket] = []
        var caps: [String: LinkCapConfig] = [:]
    }

    private let lock = NSLock()
    private let fileURL: URL?
    private let now: () -> Date
    private var storage: Storage
    private var warned80Today: Set<String> = []
    private var warned100Today: Set<String> = []
    private var dirty = false
    private var lastSave: Date = .distantPast
    private let saveQueue = DispatchQueue(label: "dev.parth.netwich.usage", qos: .utility)

    public var onCapThreshold: (@Sendable (_ linkName: String, _ percent: Int, _ usedBytes: UInt64, _ capBytes: UInt64) -> Void)?

    public init(fileURL: URL? = nil, now: @escaping () -> Date = Date.init) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        self.now = now
        if let url = self.fileURL,
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(Storage.self, from: data) {
            self.storage = decoded
        } else {
            self.storage = Storage()
        }
    }

    public static func defaultFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("Netwich", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("data_usage.json")
    }

    public static func dayKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    // MARK: - Usage recording

    public func record(link: String, bytes: UInt64) {
        guard bytes > 0 else { return }
        var thresholdEvent: (String, Int, UInt64, UInt64)?

        lock.lock()
        let today = Self.dayKey(now())
        if let idx = storage.buckets.firstIndex(where: { $0.day == today }) {
            storage.buckets[idx].bytesByLink[link, default: 0] &+= bytes
        } else {
            warned80Today.removeAll()
            warned100Today.removeAll()
            storage.buckets.append(DailyBucket(day: today, bytesByLink: [link: bytes]))
            pruneLocked()
        }
        dirty = true

        if let cap = storage.caps[link], cap.isMetered, cap.dailyCapBytes > 0 {
            let used = todayBytesLocked(for: link, today: today)
            let pct = Int(min(999, Double(used) / Double(cap.dailyCapBytes) * 100.0))
            if pct >= 100 && !warned100Today.contains(link) {
                warned100Today.insert(link)
                thresholdEvent = (link, 100, used, cap.dailyCapBytes)
            } else if pct >= 80 && !warned80Today.contains(link) {
                warned80Today.insert(link)
                thresholdEvent = (link, 80, used, cap.dailyCapBytes)
            }
        }
        let shouldPersist = dirty && now().timeIntervalSince(lastSave) >= 5.0
        if shouldPersist {
            lastSave = now()
            dirty = false
        }
        let snapshot = shouldPersist ? storage : nil
        lock.unlock()

        if let snapshot {
            persistAsync(snapshot)
        }
        if let event = thresholdEvent {
            onCapThreshold?(event.0, event.1, event.2, event.3)
        }
    }

    public func flush() {
        lock.lock()
        guard dirty else {
            lock.unlock()
            return
        }
        dirty = false
        lastSave = now()
        let snapshot = storage
        lock.unlock()
        persistSync(snapshot)
    }

    // MARK: - Cap configuration

    public func config(for link: String) -> LinkCapConfig {
        lock.lock()
        defer { lock.unlock() }
        return storage.caps[link] ?? LinkCapConfig()
    }

    public func setConfig(_ config: LinkCapConfig, for link: String) {
        lock.lock()
        storage.caps[link] = config
        warned80Today.remove(link)
        warned100Today.remove(link)
        dirty = true
        let snapshot = storage
        dirty = false
        lastSave = now()
        lock.unlock()
        persistAsync(snapshot)
    }

    // MARK: - Queries

    public func todayTotalBytes() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        let today = Self.dayKey(now())
        return storage.buckets.first(where: { $0.day == today })?.totalBytes ?? 0
    }

    public func todayBytes(for link: String) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return todayBytesLocked(for: link, today: Self.dayKey(now()))
    }

    public func isCapped(link: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let cap = storage.caps[link], cap.isMetered, cap.dailyCapBytes > 0 else {
            return false
        }
        return todayBytesLocked(for: link, today: Self.dayKey(now())) >= cap.dailyCapBytes
    }

    public func capFraction(for link: String) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let cap = storage.caps[link], cap.isMetered, cap.dailyCapBytes > 0 else {
            return nil
        }
        let used = todayBytesLocked(for: link, today: Self.dayKey(now()))
        return min(1.0, Double(used) / Double(cap.dailyCapBytes))
    }

    public func history(days: Int = 7) -> [DailyBucket] {
        lock.lock()
        defer { lock.unlock() }
        let sorted = storage.buckets.sorted { $0.day < $1.day }
        return Array(sorted.suffix(max(1, days)))
    }

    public func resetToday(for link: String? = nil) {
        lock.lock()
        let today = Self.dayKey(now())
        if let idx = storage.buckets.firstIndex(where: { $0.day == today }) {
            if let link {
                storage.buckets[idx].bytesByLink.removeValue(forKey: link)
                warned80Today.remove(link)
                warned100Today.remove(link)
            } else {
                storage.buckets[idx].bytesByLink.removeAll()
                warned80Today.removeAll()
                warned100Today.removeAll()
            }
        }
        let snapshot = storage
        dirty = false
        lastSave = now()
        lock.unlock()
        persistAsync(snapshot)
    }

    // MARK: - Internals

    private func todayBytesLocked(for link: String, today: String) -> UInt64 {
        storage.buckets.first(where: { $0.day == today })?.bytesByLink[link] ?? 0
    }

    private func pruneLocked() {
        storage.buckets.sort { $0.day < $1.day }
        if storage.buckets.count > 14 {
            storage.buckets.removeFirst(storage.buckets.count - 14)
        }
    }

    private func persistAsync(_ snapshot: Storage) {
        guard let url = fileURL else { return }
        saveQueue.async {
            Self.write(snapshot, to: url)
        }
    }

    private func persistSync(_ snapshot: Storage) {
        guard let url = fileURL else { return }
        Self.write(snapshot, to: url)
    }

    private static func write(_ snapshot: Storage, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
