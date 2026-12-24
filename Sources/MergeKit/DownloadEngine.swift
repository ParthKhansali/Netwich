import CryptoKit
import Foundation
import Network
#if canImport(AppKit)
import AppKit
#endif

public enum DownloadStatus: Codable, Sendable, Equatable {
    case queued
    case probing
    case downloading
    case paused
    case completed
    case failed(String)

    public var title: String {
        switch self {
        case .queued: return "Queued"
        case .probing: return "Probing"
        case .downloading: return "Downloading"
        case .paused: return "Paused"
        case .completed: return "Completed"
        case .failed(let msg): return "Failed: \(msg)"
        }
    }

    public var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }

    public var isActive: Bool {
        self == .downloading || self == .probing || self == .queued
    }
}

public enum DownloadLinkPolicy: Codable, Sendable, Equatable, Hashable {
    case allLinks
    case unmeteredOnly
    case pinned(String)

    public var title: String {
        switch self {
        case .allLinks: return "All Links"
        case .unmeteredOnly: return "Unmetered Only"
        case .pinned(let iface): return "Only \(iface)"
        }
    }
}

public enum DownloadCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case installers = "Installers"
    case archives = "Archives"
    case videos = "Videos"
    case audio = "Audio"
    case images = "Images"
    case documents = "Documents"
    case code = "Code"
    case other = "Other"

    public var id: String { rawValue }

    public static func classify(filename: String) -> DownloadCategory {
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "dmg", "pkg", "iso", "app", "exe", "msi", "apk", "deb": return .installers
        case "zip", "tar", "gz", "bz2", "xz", "7z", "rar": return .archives
        case "mp4", "mov", "mkv", "avi", "webm", "m4v": return .videos
        case "mp3", "wav", "m4a", "flac", "aac", "ogg": return .audio
        case "png", "jpg", "jpeg", "webp", "gif", "heic", "svg": return .images
        case "pdf", "epub", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md": return .documents
        case "swift", "ts", "js", "py", "rs", "go", "json", "yaml", "yml", "html", "css", "sql": return .code
        default: return .other
        }
    }
}

public enum DownloadError: LocalizedError, Sendable {
    case invalidResponse
    case httpError(statusCode: Int, message: String)
    case cancelled
    case serverRejectedRanges
    case incompleteTransfer(expected: Int64, actual: Int64)
    case insufficientDiskSpace(required: Int64, available: Int64)
    case remoteFileChanged
    case checksumMismatch(expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Invalid server response"
        case .httpError(let code, let msg):
            return "HTTP \(code): \(msg)"
        case .cancelled:
            return "Download cancelled"
        case .serverRejectedRanges:
            return "Server rejected byte range requests"
        case .incompleteTransfer(let expected, let actual):
            return "Transfer stopped early: got \(ByteCountFormatter.string(fromByteCount: actual, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: expected, countStyle: .file))"
        case .insufficientDiskSpace(let required, let available):
            return "Not enough free space: need \(ByteCountFormatter.string(fromByteCount: required, countStyle: .file)), \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) available"
        case .remoteFileChanged:
            return "The file changed on the server. Restart to download the new version."
        case .checksumMismatch(let expected, let actual):
            return "Checksum mismatch: expected \(expected.prefix(12))..., got \(actual.prefix(12))..."
        }
    }
}

public struct ChunkState: Codable, Sendable, Identifiable, Equatable {
    public var id: Int
    public var startByte: Int64
    public var endByte: Int64
    public var downloadedBytes: Int64
    public var assignedInterface: String?
    public var isCompleted: Bool

    public var totalBytes: Int64 {
        max(0, endByte - startByte + 1)
    }

    public var remainingBytes: Int64 {
        max(0, totalBytes - downloadedBytes)
    }

    public var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(downloadedBytes) / Double(totalBytes)))
    }

    public init(
        id: Int,
        startByte: Int64,
        endByte: Int64,
        downloadedBytes: Int64 = 0,
        assignedInterface: String? = nil,
        isCompleted: Bool = false
    ) {
        self.id = id
        self.startByte = startByte
        self.endByte = endByte
        self.downloadedBytes = downloadedBytes
        self.assignedInterface = assignedInterface
        self.isCompleted = isCompleted
    }
}

public struct DownloadRecord: Codable, Sendable {
    public var id: UUID
    public var url: URL
    public var filename: String
    public var destinationFolder: String
    public var totalBytes: Int64
    public var downloadedBytes: Int64
    public var statusTitle: String
    public var isCompleted: Bool
    public var addedDate: Date
    public var completionDate: Date?
    public var chunks: [ChunkState]
    public var etag: String?
    public var supportsRanges: Bool?
    public var expectedChecksum: String?
    public var verifiedChecksum: String?
    public var linkPolicy: DownloadLinkPolicy?
    public var averageSpeedBytesPerSec: Double?
    public var stolenSplits: Int?

    public init(
        id: UUID,
        url: URL,
        filename: String,
        destinationFolder: String,
        totalBytes: Int64,
        downloadedBytes: Int64,
        statusTitle: String,
        isCompleted: Bool,
        addedDate: Date,
        completionDate: Date?,
        chunks: [ChunkState],
        etag: String? = nil,
        supportsRanges: Bool? = nil,
        expectedChecksum: String? = nil,
        verifiedChecksum: String? = nil,
        linkPolicy: DownloadLinkPolicy? = nil,
        averageSpeedBytesPerSec: Double? = nil,
        stolenSplits: Int? = nil
    ) {
        self.id = id
        self.url = url
        self.filename = filename
        self.destinationFolder = destinationFolder
        self.totalBytes = totalBytes
        self.downloadedBytes = downloadedBytes
        self.statusTitle = statusTitle
        self.isCompleted = isCompleted
        self.addedDate = addedDate
        self.completionDate = completionDate
        self.chunks = chunks
        self.etag = etag
        self.supportsRanges = supportsRanges
        self.expectedChecksum = expectedChecksum
        self.verifiedChecksum = verifiedChecksum
        self.linkPolicy = linkPolicy
        self.averageSpeedBytesPerSec = averageSpeedBytesPerSec
        self.stolenSplits = stolenSplits
    }
}

public struct DownloadMeta: Codable, Sendable {
    public var id: UUID
    public var url: URL
    public var filename: String
    public var destinationPath: String
    public var totalBytes: Int64
    public var etag: String?
    public var chunks: [ChunkState]
    public var supportsRanges: Bool
}

public final class DownloadItem: @unchecked Sendable, Identifiable {
    public let id: UUID
    public var url: URL
    public var filename: String
    public var destinationFolder: URL
    public var totalBytes: Int64 = -1
    public var downloadedBytes: Int64 = 0
    public var speedBytesPerSec: Double = 0
    public var averageSpeedBytesPerSec: Double = 0
    public var status: DownloadStatus = .queued
    public var chunks: [ChunkState] = []
    public var supportsRanges: Bool = false
    public var etag: String?
    public var addedDate: Date = Date()
    public var startedDate: Date?
    public var completionDate: Date?
    public var userAgent: String?
    public var referer: String?
    public var cookies: String?
    public var expectedChecksum: String?
    public var verifiedChecksum: String?
    public var checksumMatches: Bool?
    public var linkPolicy: DownloadLinkPolicy = .allLinks
    public var stolenSplits: Int = 0
    public var activeStreamCount: Int = 0
    public var concurrencyOverride: Int?

    private var activeTasks: [Task<Void, Never>] = []
    private var liveURLTasks: [ObjectIdentifier: URLSessionDataTask] = [:]
    private let itemLock = NSLock()

    public var category: DownloadCategory {
        DownloadCategory.classify(filename: filename)
    }

    public var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(downloadedBytes) / Double(totalBytes)))
    }

    public var destinationFileURL: URL {
        destinationFolder.appendingPathComponent(filename)
    }

    public var partFileURL: URL {
        let netwichPart = destinationFolder.appendingPathComponent("\(filename).netwich-part")
        let legacyMergePart = destinationFolder.appendingPathComponent("\(filename).merge-part")
        if FileManager.default.fileExists(atPath: legacyMergePart.path) && !FileManager.default.fileExists(atPath: netwichPart.path) {
            return legacyMergePart
        }
        return netwichPart
    }

    public var metaFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("Netwich/metadata", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(id.uuidString).netwich-meta.json")
    }

    public var etaSeconds: TimeInterval? {
        guard speedBytesPerSec > 1024, totalBytes > downloadedBytes else { return nil }
        return Double(totalBytes - downloadedBytes) / speedBytesPerSec
    }

    public var isExpiredLinkError: Bool {
        if case .failed(let msg) = status {
            return msg.contains("403") || msg.contains("410") || msg.lowercased().contains("expired")
        }
        return false
    }

    public init(
        id: UUID = UUID(),
        url: URL,
        filename: String? = nil,
        destinationFolder: URL,
        userAgent: String? = nil,
        referer: String? = nil,
        cookies: String? = nil,
        expectedChecksum: String? = nil,
        linkPolicy: DownloadLinkPolicy = .allLinks,
        concurrencyOverride: Int? = nil
    ) {
        self.id = id
        self.url = url
        self.destinationFolder = destinationFolder
        self.filename = Self.sanitizeName(
            filename ?? url.lastPathComponent,
            fallback: "download_\(id.uuidString.prefix(8))"
        )
        self.userAgent = userAgent
        self.referer = referer
        self.cookies = cookies
        self.expectedChecksum = expectedChecksum?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.linkPolicy = linkPolicy
        self.concurrencyOverride = concurrencyOverride
    }

    /// Reduces any untrusted filename (URL, Content-Disposition, extension) to a single safe path component.
    public static func sanitizeName(_ raw: String, fallback: String) -> String {
        let decoded = raw.removingPercentEncoding ?? raw
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        let lastComponent = (trimmed as NSString).lastPathComponent
        let cleaned = lastComponent
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\0", with: "")
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." || cleaned == "/" {
            return fallback
        }
        return String(cleaned.prefix(200))
    }

    /// Picks a non-colliding filename such as `archive (1).zip` if the target file already exists.
    static func uniqueURL(for folder: URL, filename: String) -> URL {
        let fm = FileManager.default
        let candidate = folder.appendingPathComponent(filename)
        guard fm.fileExists(atPath: candidate.path) else { return candidate }

        let ns = filename as NSString
        let stem = ns.deletingPathExtension
        let ext = ns.pathExtension
        for idx in 1...999 {
            let nextName = ext.isEmpty ? "\(stem) (\(idx))" : "\(stem) (\(idx)).\(ext)"
            let nextURL = folder.appendingPathComponent(nextName)
            if !fm.fileExists(atPath: nextURL.path) {
                return nextURL
            }
        }
        return candidate
    }

    func registerURLTask(_ task: URLSessionDataTask) {
        itemLock.lock()
        liveURLTasks[ObjectIdentifier(task)] = task
        activeStreamCount = liveURLTasks.count
        itemLock.unlock()
    }

    func unregisterURLTask(_ task: URLSessionDataTask) {
        itemLock.lock()
        liveURLTasks.removeValue(forKey: ObjectIdentifier(task))
        activeStreamCount = liveURLTasks.count
        itemLock.unlock()
    }

    func cancelTasks() {
        itemLock.lock()
        let tasks = activeTasks
        activeTasks.removeAll()
        let urlTasks = Array(liveURLTasks.values)
        liveURLTasks.removeAll()
        activeStreamCount = 0
        itemLock.unlock()

        for task in urlTasks {
            task.cancel()
        }
        for task in tasks {
            task.cancel()
        }
    }

    func addTask(_ task: Task<Void, Never>) {
        itemLock.lock()
        activeTasks.append(task)
        itemLock.unlock()
    }

    /// Atomically returns the current endByte limit for a chunk so dynamic work stealing
    /// can shrink a slow chunk's tail while it is actively downloading.
    public func currentEndByte(for chunkId: Int) -> Int64? {
        itemLock.lock()
        defer { itemLock.unlock() }
        return chunks.first(where: { $0.id == chunkId })?.endByte
    }

    public func updateChunkProgress(chunkId: Int, chunkDownloaded: Int64, deltaBytes: Int64) {
        itemLock.lock()
        downloadedBytes += deltaBytes
        if let idx = chunks.firstIndex(where: { $0.id == chunkId }) {
            chunks[idx].downloadedBytes = chunkDownloaded
        }
        itemLock.unlock()
    }

    public func markChunkCompleted(chunkId: Int) {
        itemLock.lock()
        if let idx = chunks.firstIndex(where: { $0.id == chunkId }) {
            chunks[idx].isCompleted = true
        }
        itemLock.unlock()
    }

    public func setChunkInterface(chunkId: Int, interface: String?) {
        itemLock.lock()
        if let idx = chunks.firstIndex(where: { $0.id == chunkId }) {
            chunks[idx].assignedInterface = interface
        }
        itemLock.unlock()
    }

    public func setChunkDownloaded(chunkId: Int, downloaded: Int64) {
        itemLock.lock()
        if let idx = chunks.firstIndex(where: { $0.id == chunkId }) {
            let previous = chunks[idx].downloadedBytes
            chunks[idx].downloadedBytes = downloaded
            downloadedBytes = max(0, downloadedBytes + (downloaded - previous))
        }
        itemLock.unlock()
    }

    public func addDownloadedBytes(_ delta: Int64) {
        itemLock.lock()
        downloadedBytes += delta
        itemLock.unlock()
    }

    public func snapshotChunks() -> [ChunkState] {
        itemLock.lock()
        defer { itemLock.unlock() }
        return chunks
    }

    /// IDM-style dynamic work stealing: splits the remaining tail of the slowest/largest
    /// incomplete chunk into two non-overlapping halves. Returns the new stolen chunk or nil.
    public func stealHalfOfLargestRemainingChunk(minSplitBytes: Int64 = 2 * 1024 * 1024) -> ChunkState? {
        itemLock.lock()
        defer { itemLock.unlock() }

        guard let victimIdx = Self.pickStealVictimIndex(in: chunks, minSplitBytes: minSplitBytes) else {
            return nil
        }

        let victim = chunks[victimIdx]
        let remainingStart = victim.startByte + victim.downloadedBytes
        let remaining = victim.endByte - remainingStart + 1
        guard remaining >= minSplitBytes else { return nil }

        let stealStart = remainingStart + (remaining / 2)
        let originalEnd = victim.endByte
        chunks[victimIdx].endByte = stealStart - 1

        let nextId = (chunks.map(\.id).max() ?? -1) + 1
        let stolen = ChunkState(
            id: nextId,
            startByte: stealStart,
            endByte: originalEnd,
            downloadedBytes: 0,
            assignedInterface: nil,
            isCompleted: false
        )
        chunks.append(stolen)
        stolenSplits += 1
        return stolen
    }

    static func pickStealVictimIndex(in chunks: [ChunkState], minSplitBytes: Int64) -> Int? {
        var bestIdx: Int?
        var bestRemaining: Int64 = minSplitBytes - 1
        for (idx, chunk) in chunks.enumerated() where !chunk.isCompleted {
            let rem = chunk.remainingBytes
            if rem > bestRemaining {
                bestRemaining = rem
                bestIdx = idx
            }
        }
        return bestIdx
    }

    /// Checks whether all chunks form a contiguous, gap-free coverage of `0..<totalBytes`.
    public static func validateCoverage(chunks: [ChunkState], totalBytes: Int64) -> Bool {
        guard totalBytes > 0, !chunks.isEmpty else { return false }
        let sorted = chunks.sorted { $0.startByte < $1.startByte }
        var expectedStart: Int64 = 0
        for chunk in sorted {
            if chunk.startByte != expectedStart { return false }
            if chunk.endByte < chunk.startByte { return false }
            expectedStart = chunk.endByte + 1
        }
        return expectedStart == totalBytes
    }
}

/// Token-bucket global download bandwidth limiter. Thread-safe, zero allocations.
public final class BandwidthLimiter: @unchecked Sendable {
    private let lock = NSLock()
    private var limitBytesPerSecStorage: Int64 = 0
    private var nextAllowedTime: CFAbsoluteTime = 0

    public init(limitBytesPerSec: Int64 = 0) {
        self.limitBytesPerSecStorage = max(0, limitBytesPerSec)
    }

    public var limitBytesPerSec: Int64 {
        get {
            lock.lock()
            defer { lock.unlock() }
            return limitBytesPerSecStorage
        }
        set {
            lock.lock()
            limitBytesPerSecStorage = max(0, newValue)
            nextAllowedTime = CFAbsoluteTimeGetCurrent()
            lock.unlock()
        }
    }

    /// Sleeps briefly on the delegate queue when global throughput exceeds the configured cap.
    public func throttle(bytes: Int) {
        guard bytes > 0 else { return }
        let sleepDuration: TimeInterval

        lock.lock()
        let limit = limitBytesPerSecStorage
        guard limit > 0 else {
            lock.unlock()
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        let cost = Double(bytes) / Double(limit)
        let scheduled = max(now, nextAllowedTime) + cost
        nextAllowedTime = scheduled
        sleepDuration = scheduled - now
        lock.unlock()

        if sleepDuration > 0.002 {
            Thread.sleep(forTimeInterval: min(sleepDuration, 0.5))
        }
    }
}

/// Lock-free positional writer backed by POSIX `pwrite`.
final class ChunkFileWriter: @unchecked Sendable {
    private let descriptor: Int32

    init(handle: FileHandle) {
        self.descriptor = handle.fileDescriptor
    }

    func write(offset: UInt64, data: Data) throws {
        guard !data.isEmpty else { return }
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < data.count {
                let count = pwrite(
                    descriptor,
                    base.advanced(by: written),
                    data.count - written,
                    off_t(offset) + off_t(written)
                )
                if count <= 0 {
                    if errno == EINTR { continue }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                written += count
            }
        }
    }
}

final class ChunkDownloadDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let item: DownloadItem
    private let chunkId: Int
    private let writer: ChunkFileWriter
    private let limiter: BandwidthLimiter
    private var writeOffset: UInt64
    private let progressCallback: (Int64) -> Void
    private let continuation: CheckedContinuation<Int64, Error>
    private var downloadedBytes: Int64 = 0
    private var isCompleted = false
    private let lock = NSLock()
    private weak var ownerTask: URLSessionDataTask?

    init(
        item: DownloadItem,
        chunkId: Int,
        startOffset: UInt64,
        writer: ChunkFileWriter,
        limiter: BandwidthLimiter,
        progressCallback: @escaping (Int64) -> Void,
        continuation: CheckedContinuation<Int64, Error>
    ) {
        self.item = item
        self.chunkId = chunkId
        self.writeOffset = startOffset
        self.writer = writer
        self.limiter = limiter
        self.progressCallback = progressCallback
        self.continuation = continuation
    }

    func attach(task: URLSessionDataTask) {
        ownerTask = task
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            finish(with: .failure(DownloadError.invalidResponse), session: session)
            completionHandler(.cancel)
            return
        }

        if writeOffset > 0 && http.statusCode == 200 {
            finish(with: .failure(DownloadError.serverRejectedRanges), session: session)
            completionHandler(.cancel)
            return
        }

        guard http.statusCode == 206 || http.statusCode == 200 else {
            let msg = HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            if http.statusCode == 403 || http.statusCode == 410 {
                finish(with: .failure(DownloadError.httpError(statusCode: http.statusCode, message: "Download link expired or denied (\(msg)). Use Refresh Link to resume without losing progress.")), session: session)
            } else {
                finish(with: .failure(DownloadError.httpError(statusCode: http.statusCode, message: msg)), session: session)
            }
            completionHandler(.cancel)
            return
        }

        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard !isCompleted else {
            lock.unlock()
            return
        }

        // Dynamic work stealing may have shortened this chunk's `endByte` mid-flight.
        let endLimit = UInt64(max(0, item.currentEndByte(for: chunkId) ?? Int64.max))
        guard writeOffset <= endLimit else {
            lock.unlock()
            dataTask.cancel()
            finish(with: .success(downloadedBytes), session: session)
            return
        }

        let allowedCount = Int(min(UInt64(data.count), (endLimit - writeOffset) + 1))
        let slice = allowedCount == data.count ? data : data.prefix(allowedCount)
        let offset = writeOffset
        writeOffset += UInt64(slice.count)
        downloadedBytes += Int64(slice.count)
        let hitDynamicEnd = writeOffset > endLimit
        lock.unlock()

        do {
            try writer.write(offset: offset, data: slice)
            progressCallback(Int64(slice.count))
            limiter.throttle(bytes: slice.count)
            if hitDynamicEnd {
                dataTask.cancel()
                finish(with: .success(downloadedBytes), session: session)
            }
        } catch {
            dataTask.cancel()
            finish(with: .failure(error), session: session)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            finish(with: .failure(error), session: session)
        } else {
            finish(with: .success(downloadedBytes), session: session)
        }
    }

    private func finish(with result: Result<Int64, Error>, session: URLSession) {
        lock.lock()
        guard !isCompleted else {
            lock.unlock()
            return
        }
        isCompleted = true
        let task = ownerTask
        lock.unlock()

        if let task {
            item.unregisterURLTask(task)
        }
        DispatchQueue.global(qos: .utility).async {
            session.finishTasksAndInvalidate()
        }

        switch result {
        case .success(let count):
            continuation.resume(returning: count)
        case .failure(let err):
            continuation.resume(throwing: err)
        }
    }
}

final class SingleStreamDownloadDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let item: DownloadItem
    private let handle: FileHandle
    private let limiter: BandwidthLimiter
    private let isResuming: Bool
    private var writeOffset: UInt64
    private let progressCallback: (Int64, Int64) -> Void
    private let continuation: CheckedContinuation<Int64, Error>
    private var downloadedBytes: Int64 = 0
    private var totalBytes: Int64 = -1
    private var isCompleted = false
    private let lock = NSLock()
    private weak var ownerTask: URLSessionDataTask?

    init(
        item: DownloadItem,
        handle: FileHandle,
        limiter: BandwidthLimiter,
        isResuming: Bool,
        initialOffset: UInt64,
        progressCallback: @escaping (Int64, Int64) -> Void,
        continuation: CheckedContinuation<Int64, Error>
    ) {
        self.item = item
        self.handle = handle
        self.limiter = limiter
        self.isResuming = isResuming
        self.writeOffset = initialOffset
        self.progressCallback = progressCallback
        self.continuation = continuation
    }

    func attach(task: URLSessionDataTask) {
        ownerTask = task
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            finish(with: .failure(DownloadError.invalidResponse), session: session)
            completionHandler(.cancel)
            return
        }

        guard (200...299).contains(http.statusCode) else {
            let msg = HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            if http.statusCode == 403 || http.statusCode == 410 {
                finish(with: .failure(DownloadError.httpError(statusCode: http.statusCode, message: "Download link expired or denied (\(msg)). Use Refresh Link to resume.")), session: session)
            } else {
                finish(with: .failure(DownloadError.httpError(statusCode: http.statusCode, message: msg)), session: session)
            }
            completionHandler(.cancel)
            return
        }

        if let cr = http.value(forHTTPHeaderField: "Content-Range"),
           let totalStr = cr.components(separatedBy: "/").last,
           let total = Int64(totalStr) {
            totalBytes = total
        } else if http.expectedContentLength > 0 {
            totalBytes = http.expectedContentLength + (isResuming ? Int64(writeOffset) : 0)
        }

        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard !isCompleted else {
            lock.unlock()
            return
        }
        let offset = writeOffset
        writeOffset += UInt64(data.count)
        downloadedBytes += Int64(data.count)
        let reportedTotal = totalBytes
        lock.unlock()

        do {
            try handle.seek(toOffset: offset)
            try handle.write(contentsOf: data)
            progressCallback(Int64(data.count), reportedTotal)
            limiter.throttle(bytes: data.count)
        } catch {
            dataTask.cancel()
            finish(with: .failure(error), session: session)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            finish(with: .failure(error), session: session)
        } else {
            finish(with: .success(downloadedBytes), session: session)
        }
    }

    private func finish(with result: Result<Int64, Error>, session: URLSession) {
        lock.lock()
        guard !isCompleted else {
            lock.unlock()
            return
        }
        isCompleted = true
        let task = ownerTask
        lock.unlock()

        if let task {
            item.unregisterURLTask(task)
        }
        DispatchQueue.global(qos: .utility).async {
            session.finishTasksAndInvalidate()
        }

        switch result {
        case .success(let count):
            continuation.resume(returning: count)
        case .failure(let err):
            continuation.resume(throwing: err)
        }
    }
}

/// Core multi-link download engine with IDM-style dynamic work stealing, live queue
/// management, bandwidth throttling, SHA-256/MD5 verification, and expired-link refresh.
public final class DownloadManager: @unchecked Sendable {
    public static let shared = DownloadManager()

    public var defaultDestination: URL
    public var defaultConcurrency: Int = 8
    public var maxConcurrentDownloads: Int = 3
    public var autoCategorize: Bool = false
    public var localProxyPort: UInt16 = 1080
    public var useLocalProxyForChunks: Bool = true
    public let bandwidthLimiter = BandwidthLimiter()

    private let managerLock = NSLock()
    private var downloads: [UUID: DownloadItem] = [:]
    private var scheduler: Scheduler?
    private var speedTimer: Timer?
    private var lastRecordedBytes: [UUID: Int64] = [:]
    private var notifyPending = false
    private var lastNotifyTime: Date = .distantPast
    private let persistenceQueue = DispatchQueue(label: "dev.parth.netwich.persistence", qos: .utility)
    private let customHistoryFileURL: URL?

    public var onDownloadsChanged: (([DownloadItem]) -> Void)?
    public var onDownloadFinished: (@Sendable (DownloadItem) -> Void)?
    public var onDownloadFailed: (@Sendable (DownloadItem, String) -> Void)?

    public init(defaultDestination: URL? = nil, scheduler: Scheduler? = nil, historyFileURL: URL? = nil) {
        self.customHistoryFileURL = historyFileURL
        if let dest = defaultDestination {
            self.defaultDestination = dest
        } else {
            self.defaultDestination = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        }
        self.scheduler = scheduler

        restoreSavedDownloads()

        DispatchQueue.main.async { [weak self] in
            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.updateSpeeds()
            }
            timer.tolerance = 0.2
            RunLoop.main.add(timer, forMode: .common)
            self?.speedTimer = timer
        }
    }

    public func setScheduler(_ sched: Scheduler) {
        managerLock.lock()
        self.scheduler = sched
        managerLock.unlock()
    }

    public func setSpeedLimit(bytesPerSec: Int64) {
        bandwidthLimiter.limitBytesPerSec = bytesPerSec
    }

    public var allDownloads: [DownloadItem] {
        managerLock.lock()
        defer { managerLock.unlock() }
        return Array(downloads.values).sorted { $0.addedDate > $1.addedDate }
    }

    // MARK: - Download Management API

    @discardableResult
    public func addDownload(
        url: URL,
        destinationFolder: URL? = nil,
        customFilename: String? = nil,
        userAgent: String? = nil,
        referer: String? = nil,
        cookies: String? = nil,
        expectedChecksum: String? = nil,
        linkPolicy: DownloadLinkPolicy = .allLinks,
        concurrency: Int? = nil,
        startImmediately: Bool = true
    ) -> DownloadItem {
        var dest = destinationFolder ?? defaultDestination
        let tentativeName = customFilename ?? url.lastPathComponent
        if autoCategorize {
            let categoryFolder = dest.appendingPathComponent(DownloadCategory.classify(filename: tentativeName).rawValue, isDirectory: true)
            try? FileManager.default.createDirectory(at: categoryFolder, withIntermediateDirectories: true)
            dest = categoryFolder
        }

        let item = DownloadItem(
            url: url,
            filename: customFilename,
            destinationFolder: dest,
            userAgent: userAgent,
            referer: referer,
            cookies: cookies,
            expectedChecksum: expectedChecksum,
            linkPolicy: linkPolicy,
            concurrencyOverride: concurrency
        )

        managerLock.lock()
        downloads[item.id] = item
        managerLock.unlock()

        saveHistory()
        notifyChange()

        if startImmediately {
            pumpQueue()
        }
        return item
    }

    @discardableResult
    public func addBatch(
        urls: [URL],
        destinationFolder: URL? = nil,
        linkPolicy: DownloadLinkPolicy = .allLinks,
        concurrency: Int? = nil
    ) -> [DownloadItem] {
        urls.map { url in
            addDownload(
                url: url,
                destinationFolder: destinationFolder,
                linkPolicy: linkPolicy,
                concurrency: concurrency,
                startImmediately: true
            )
        }
    }

    public func refreshExpiredLink(id: UUID, newURL: URL) {
        managerLock.lock()
        guard let item = downloads[id] else {
            managerLock.unlock()
            return
        }
        item.cancelTasks()
        item.url = newURL
        item.status = .queued
        managerLock.unlock()
        saveHistory()
        notifyChange(force: true)
        pumpQueue()
    }

    public func pauseDownload(id: UUID) {
        managerLock.lock()
        guard let item = downloads[id] else {
            managerLock.unlock()
            return
        }
        item.status = .paused
        item.speedBytesPerSec = 0
        lastRecordedBytes.removeValue(forKey: id)
        item.cancelTasks()
        saveMetadata(for: item)
        managerLock.unlock()

        saveHistory()
        notifyChange(force: true)
        pumpQueue()
    }

    public func resumeDownload(id: UUID) {
        managerLock.lock()
        guard let item = downloads[id], item.status == .paused || item.status.isFailed else {
            managerLock.unlock()
            return
        }
        item.status = .queued
        managerLock.unlock()

        notifyChange(force: true)
        pumpQueue()
    }

    public func cancelDownload(id: UUID) {
        pauseDownload(id: id)
        managerLock.lock()
        if let item = downloads[id] {
            item.status = .failed("Cancelled by user")
            lastRecordedBytes.removeValue(forKey: id)
            try? FileManager.default.removeItem(at: item.partFileURL)
            try? FileManager.default.removeItem(at: item.metaFileURL)
        }
        managerLock.unlock()
        saveHistory()
        notifyChange(force: true)
    }

    public func deleteDownload(id: UUID, removeFile: Bool = false) {
        managerLock.lock()
        let existing = downloads[id]
        existing?.cancelTasks()
        downloads.removeValue(forKey: id)
        lastRecordedBytes.removeValue(forKey: id)
        managerLock.unlock()

        if let item = existing {
            try? FileManager.default.removeItem(at: item.partFileURL)
            try? FileManager.default.removeItem(at: item.metaFileURL)
            if removeFile {
                try? FileManager.default.removeItem(at: item.destinationFileURL)
            }
        }
        saveHistory()
        notifyChange(force: true)
        pumpQueue()
    }

    public func clearCompleted() {
        managerLock.lock()
        let removed = downloads.filter { $0.value.status == .completed }.map(\.value)
        downloads = downloads.filter { $0.value.status != .completed }
        for item in removed {
            lastRecordedBytes.removeValue(forKey: item.id)
        }
        managerLock.unlock()

        for item in removed {
            try? FileManager.default.removeItem(at: item.partFileURL)
            try? FileManager.default.removeItem(at: item.metaFileURL)
        }

        saveHistory()
        notifyChange(force: true)
    }

    public func restartDownload(id: UUID) {
        managerLock.lock()
        guard let item = downloads[id] else {
            managerLock.unlock()
            return
        }
        item.cancelTasks()
        item.status = .queued
        item.downloadedBytes = 0
        item.chunks.removeAll()
        item.speedBytesPerSec = 0
        item.stolenSplits = 0
        item.verifiedChecksum = nil
        item.checksumMatches = nil
        lastRecordedBytes.removeValue(forKey: id)
        try? FileManager.default.removeItem(at: item.partFileURL)
        try? FileManager.default.removeItem(at: item.metaFileURL)
        managerLock.unlock()

        saveHistory()
        notifyChange(force: true)
        pumpQueue()
    }

    public func setLinkPolicy(id: UUID, policy: DownloadLinkPolicy) {
        managerLock.lock()
        downloads[id]?.linkPolicy = policy
        managerLock.unlock()
        saveHistory()
        notifyChange(force: true)
    }

    /// Computes SHA-256 (or MD5 if expected hash is 32 hex chars) on a background queue.
    public func verifyChecksum(id: UUID, expected: String? = nil) async -> (hash: String, matches: Bool?)? {
        guard let (item, targetHash, fileURL) = managerLock.withLock({ () -> (DownloadItem, String?, URL)? in
            guard let item = downloads[id] else { return nil }
            if let expected {
                item.expectedChecksum = expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
            return (item, item.expectedChecksum, item.destinationFileURL)
        }) else { return nil }

        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let useMD5 = (targetHash?.count == 32)

        guard let computed = await Task.detached(priority: .utility, operation: {
            Self.computeHash(of: fileURL, md5: useMD5)
        }).value else { return nil }

        let matches: Bool?
        if let targetHash, !targetHash.isEmpty {
            matches = (computed.lowercased() == targetHash.lowercased())
        } else {
            matches = nil
        }

        managerLock.withLock {
            item.verifiedChecksum = computed
            item.checksumMatches = matches
        }
        saveHistory()
        notifyChange(force: true)
        return (computed, matches)
    }

    public static func computeHash(of fileURL: URL, md5: Bool = false) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        let chunkSize = 1024 * 1024

        if md5 {
            var hasher = Insecure.MD5()
            while true {
                let data = handle.readData(ofLength: chunkSize)
                if data.isEmpty { break }
                hasher.update(data: data)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        } else {
            var hasher = SHA256()
            while true {
                let data = handle.readData(ofLength: chunkSize)
                if data.isEmpty { break }
                hasher.update(data: data)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }

    // MARK: - Queue Dispatcher

    private func pumpQueue() {
        managerLock.lock()
        let activeCount = downloads.values.filter { $0.status == .downloading || $0.status == .probing }.count
        let availableSlots = max(0, maxConcurrentDownloads - activeCount)
        let queued = downloads.values
            .filter { $0.status == .queued }
            .sorted { $0.addedDate < $1.addedDate }
            .prefix(availableSlots)
        let toStart = Array(queued)
        for item in toStart {
            item.status = .probing
        }
        managerLock.unlock()

        for item in toStart {
            startDownload(item, concurrency: item.concurrencyOverride ?? defaultConcurrency)
        }
    }

    // MARK: - Download Execution

    private func startDownload(_ item: DownloadItem, concurrency: Int) {
        let task = Task { [weak self] in
            guard let self = self else { return }
            item.startedDate = Date()
            self.notifyChange(force: true)

            do {
                let probe = try await self.probe(item: item)
                if let finalURL = probe.finalURL {
                    item.url = finalURL
                }

                let hasProgress = item.downloadedBytes > 0 || item.chunks.contains { $0.downloadedBytes > 0 }
                if hasProgress {
                    let etagChanged = probe.etag != nil && item.etag != nil && probe.etag != item.etag
                    let sizeChanged = probe.contentLength > 0 && item.totalBytes > 0 && probe.contentLength != item.totalBytes
                    if etagChanged || sizeChanged {
                        try? FileManager.default.removeItem(at: item.partFileURL)
                        item.chunks.removeAll()
                        item.downloadedBytes = 0
                    }
                }

                item.totalBytes = probe.contentLength
                item.supportsRanges = probe.supportsRanges
                item.etag = probe.etag
                if let name = probe.suggestedFilename, !name.isEmpty, item.filename.hasPrefix("download_") {
                    item.filename = DownloadItem.sanitizeName(name, fallback: item.filename)
                }

                // Skip re-downloading if exact completed file already sits on disk.
                if FileManager.default.fileExists(atPath: item.destinationFileURL.path) &&
                    item.totalBytes > 0 &&
                    (try? FileManager.default.attributesOfItem(atPath: item.destinationFileURL.path)[.size] as? Int64) == item.totalBytes &&
                    item.downloadedBytes == 0 {
                    item.status = .completed
                    item.downloadedBytes = item.totalBytes
                    item.completionDate = Date()
                    self.saveHistory()
                    self.notifyChange(force: true)
                    self.pumpQueue()
                    return
                }

                let isMultiChunk = item.supportsRanges && item.totalBytes > 1_048_576 && concurrency > 1

                if isMultiChunk {
                    try await self.downloadParallel(item: item, concurrency: concurrency)
                } else {
                    try await self.downloadSingle(item: item)
                }

                try self.finalizeDownload(item: item)

                // Optional SHA-256 / MD5 verification immediately after completion.
                if let expected = item.expectedChecksum, !expected.isEmpty {
                    let useMD5 = (expected.count == 32)
                    if let actual = Self.computeHash(of: item.destinationFileURL, md5: useMD5) {
                        item.verifiedChecksum = actual
                        let ok = actual.lowercased() == expected.lowercased()
                        item.checksumMatches = ok
                        if !ok {
                            throw DownloadError.checksumMismatch(expected: expected, actual: actual)
                        }
                    }
                }

                let elapsed = max(0.25, Date().timeIntervalSince(item.startedDate ?? Date()))
                item.averageSpeedBytesPerSec = Double(item.downloadedBytes) / elapsed
                item.status = .completed
                item.completionDate = Date()
                item.speedBytesPerSec = 0
                item.activeStreamCount = 0
                self.saveHistory()
                self.notifyChange(force: true)
                self.onDownloadFinished?(item)

                #if canImport(AppKit)
                DispatchQueue.main.async {
                    NSSound(named: "Glass")?.play()
                    NSApp?.requestUserAttention(.informationalRequest)
                }
                #endif

                self.pumpQueue()
            } catch {
                if Task.isCancelled || item.status == .paused {
                    self.pumpQueue()
                    return
                }
                item.status = .failed(error.localizedDescription)
                item.speedBytesPerSec = 0
                item.activeStreamCount = 0
                self.saveHistory()
                self.notifyChange(force: true)
                self.onDownloadFailed?(item, error.localizedDescription)
                self.pumpQueue()
            }
        }

        item.addTask(task)
    }

    // MARK: - Parallel Chunk Downloader with Dynamic Work Stealing

    private func downloadParallel(item: DownloadItem, concurrency: Int) async throws {
        try ensureDiskSpace(for: item)

        let partPath = item.partFileURL.path
        if !FileManager.default.fileExists(atPath: partPath) {
            FileManager.default.createFile(atPath: partPath, contents: nil)
            let handle = try FileHandle(forWritingTo: item.partFileURL)
            try handle.truncate(atOffset: UInt64(item.totalBytes))
            try handle.close()
        }

        if item.chunks.isEmpty {
            let total = item.totalBytes
            let initialCount = min(concurrency, max(2, Int(total / (512 * 1024))))
            let chunkSize = total / Int64(initialCount)
            var newChunks: [ChunkState] = []

            for i in 0..<initialCount {
                let start = Int64(i) * chunkSize
                let end = (i == initialCount - 1) ? total - 1 : (start + chunkSize - 1)
                newChunks.append(ChunkState(id: i, startByte: start, endByte: end))
            }
            item.chunks = newChunks
            saveMetadata(for: item)
        }

        item.status = .downloading
        notifyChange(force: true)

        let chunkFileHandle = try FileHandle(forWritingTo: item.partFileURL)
        let chunkWriter = ChunkFileWriter(handle: chunkFileHandle)
        defer { try? chunkFileHandle.close() }

        let interfaces = getCandidateInterfaces(for: item.linkPolicy)
        let minStealBytes: Int64 = 2 * 1024 * 1024

        try await withThrowingTaskGroup(of: (Int, String?).self) { group in
            var pendingQueue: [ChunkState] = item.snapshotChunks().filter { !$0.isCompleted }
            var inFlight = 0
            var assignIndex = 0

            func nextInterface(avoiding bad: String? = nil) -> String? {
                guard !interfaces.isEmpty else { return nil }
                if interfaces.count == 1 { return interfaces[0] }
                for _ in 0..<interfaces.count {
                    let candidate = interfaces[assignIndex % interfaces.count]
                    assignIndex += 1
                    if candidate != bad { return candidate }
                }
                return interfaces[0]
            }

            func launch(_ chunk: ChunkState, preferredInterface: String?) {
                let iface = preferredInterface
                item.setChunkInterface(chunkId: chunk.id, interface: iface)
                inFlight += 1
                group.addTask {
                    try await self.downloadChunk(
                        item: item,
                        chunk: chunk,
                        writer: chunkWriter,
                        initialInterface: iface,
                        candidateInterfaces: interfaces
                    )
                    return (chunk.id, iface)
                }
            }

            while inFlight < concurrency && !pendingQueue.isEmpty {
                let nextChunk = pendingQueue.removeFirst()
                launch(nextChunk, preferredInterface: nextInterface())
            }

            while let (finishedChunkId, finishedInterface) = try await group.next() {
                inFlight -= 1
                item.markChunkCompleted(chunkId: finishedChunkId)
                saveMetadata(for: item)
                notifyChange()

                // Launch queued chunk first; otherwise steal half of the slowest remaining chunk!
                while inFlight < concurrency {
                    if !pendingQueue.isEmpty {
                        let nextChunk = pendingQueue.removeFirst()
                        launch(nextChunk, preferredInterface: finishedInterface ?? nextInterface())
                    } else if let stolen = item.stealHalfOfLargestRemainingChunk(minSplitBytes: minStealBytes) {
                        // Prefer the fast interface that just finished early!
                        launch(stolen, preferredInterface: finishedInterface ?? nextInterface())
                    } else {
                        break
                    }
                }
            }
        }
    }

    private func downloadChunk(
        item: DownloadItem,
        chunk: ChunkState,
        writer: ChunkFileWriter,
        initialInterface: String?,
        candidateInterfaces: [String]
    ) async throws {
        var localDownloaded = chunk.downloadedBytes
        var attempts = 0
        let maxAttempts = 5
        var currentInterface = initialInterface
        var useProxy = useLocalProxyForChunks && localProxyPort > 0

        while attempts < maxAttempts {
            let currentEnd = item.currentEndByte(for: chunk.id) ?? chunk.endByte
            let targetTotal = max(0, currentEnd - chunk.startByte + 1)
            if localDownloaded >= targetTotal { break }

            attempts += 1
            try Task.checkCancellation()

            let currentOffset = chunk.startByte + localDownloaded
            guard currentOffset <= currentEnd else { break }

            var request = URLRequest(url: item.url)
            request.setValue("bytes=\(currentOffset)-\(currentEnd)", forHTTPHeaderField: "Range")
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            request.setValue("*/*", forHTTPHeaderField: "Accept")
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.setValue(item.userAgent ?? Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            if let ref = item.referer, !ref.isEmpty { request.setValue(ref, forHTTPHeaderField: "Referer") }
            if let cookies = item.cookies, !cookies.isEmpty { request.setValue(cookies, forHTTPHeaderField: "Cookie") }

            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 25
            config.timeoutIntervalForResource = 3600
            config.waitsForConnectivity = true
            config.httpMaximumConnectionsPerHost = 1

            if useProxy {
                var proxyDict: [String: Any] = [
                    kCFNetworkProxiesSOCKSEnable as String: 1,
                    kCFNetworkProxiesSOCKSProxy as String: "127.0.0.1",
                    kCFNetworkProxiesSOCKSPort as String: Int(localProxyPort)
                ]
                if let iface = currentInterface, !iface.isEmpty {
                    proxyDict[kCFProxyUsernameKey as String] = iface
                    proxyDict[kCFProxyPasswordKey as String] = "netwich"
                }
                config.connectionProxyDictionary = proxyDict
            } else {
                config.connectionProxyDictionary = [:]
            }

            do {
                _ = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int64, Error>) in
                    let delegate = ChunkDownloadDelegate(
                        item: item,
                        chunkId: chunk.id,
                        startOffset: UInt64(currentOffset),
                        writer: writer,
                        limiter: bandwidthLimiter,
                        progressCallback: { bytesCount in
                            localDownloaded += bytesCount
                            item.updateChunkProgress(
                                chunkId: chunk.id,
                                chunkDownloaded: localDownloaded,
                                deltaBytes: bytesCount
                            )
                        },
                        continuation: continuation
                    )

                    let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
                    let task = session.dataTask(with: request)
                    delegate.attach(task: task)
                    item.registerURLTask(task)
                    task.resume()
                }
            } catch {
                if Task.isCancelled || item.status == .paused { throw CancellationError() }
                if let dlErr = error as? DownloadError {
                    if case .serverRejectedRanges = dlErr { throw dlErr }
                    if case .httpError(let code, _) = dlErr, code == 403 || code == 410 { throw dlErr }
                }

                // Fail over to a different healthy adapter instead of scrapping the whole file!
                if candidateInterfaces.count > 1,
                   let next = candidateInterfaces.first(where: { $0 != currentInterface }) {
                    currentInterface = next
                    item.setChunkInterface(chunkId: chunk.id, interface: next)
                } else if useProxy {
                    useProxy = false
                }

                if attempts >= maxAttempts {
                    throw error
                }
                try? await Task.sleep(nanoseconds: UInt64(attempts) * 350_000_000)
            }
        }

        let finalEnd = item.currentEndByte(for: chunk.id) ?? chunk.endByte
        let expected = max(0, finalEnd - chunk.startByte + 1)
        guard localDownloaded >= expected else {
            throw DownloadError.incompleteTransfer(expected: expected, actual: localDownloaded)
        }
    }

    // MARK: - Single Stream Downloader (Fallback)

    private func downloadSingle(item: DownloadItem) async throws {
        item.status = .downloading
        notifyChange(force: true)

        var attempts = 0
        let maxAttempts = 4

        while (item.totalBytes <= 0 || item.downloadedBytes < item.totalBytes) && attempts < maxAttempts {
            attempts += 1
            try Task.checkCancellation()

            var request = URLRequest(url: item.url)
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            request.setValue("*/*", forHTTPHeaderField: "Accept")
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.setValue(item.userAgent ?? Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            if let ref = item.referer, !ref.isEmpty { request.setValue(ref, forHTTPHeaderField: "Referer") }
            if let cookies = item.cookies, !cookies.isEmpty { request.setValue(cookies, forHTTPHeaderField: "Cookie") }

            let isResuming = item.downloadedBytes > 0 && item.supportsRanges
            if isResuming {
                request.setValue("bytes=\(item.downloadedBytes)-", forHTTPHeaderField: "Range")
            }

            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 45
            config.timeoutIntervalForResource = 86400
            config.connectionProxyDictionary = [:]

            let partPath = item.partFileURL.path
            if !FileManager.default.fileExists(atPath: partPath) {
                FileManager.default.createFile(atPath: partPath, contents: nil)
            }

            let handle = try FileHandle(forWritingTo: item.partFileURL)
            if !isResuming && attempts == 1 && item.downloadedBytes == 0 {
                try handle.truncate(atOffset: 0)
            }

            do {
                _ = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int64, Error>) in
                    let delegate = SingleStreamDownloadDelegate(
                        item: item,
                        handle: handle,
                        limiter: bandwidthLimiter,
                        isResuming: isResuming,
                        initialOffset: UInt64(item.downloadedBytes),
                        progressCallback: { bytesRead, totalBytes in
                            item.addDownloadedBytes(bytesRead)
                            if totalBytes > 0 && item.totalBytes <= 0 {
                                item.totalBytes = totalBytes
                            }
                        },
                        continuation: continuation
                    )

                    let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
                    let task = session.dataTask(with: request)
                    delegate.attach(task: task)
                    item.registerURLTask(task)
                    task.resume()
                }
                try? handle.close()

                if item.totalBytes > 0 && item.downloadedBytes >= item.totalBytes { break }
                if item.totalBytes <= 0 { break }
            } catch {
                try? handle.close()
                if Task.isCancelled || item.status == .paused { throw CancellationError() }
                if attempts >= maxAttempts { throw error }
                try? await Task.sleep(nanoseconds: UInt64(attempts) * 500_000_000)
            }
        }
    }

    private func finalizeDownload(item: DownloadItem) throws {
        if item.totalBytes > 0 {
            let onDisk = (try? FileManager.default.attributesOfItem(atPath: item.partFileURL.path)[.size] as? Int64) ?? 0
            guard onDisk == item.totalBytes else {
                throw DownloadError.incompleteTransfer(expected: item.totalBytes, actual: onDisk)
            }
        }

        // Collision-safe final rename so existing user files are never silently overwritten.
        let uniqueDest = DownloadItem.uniqueURL(for: item.destinationFolder, filename: item.filename)
        item.filename = uniqueDest.lastPathComponent
        try FileManager.default.moveItem(at: item.partFileURL, to: uniqueDest)

        persistenceQueue.sync {
            try? FileManager.default.removeItem(at: item.metaFileURL)
            let legacyMeta = item.destinationFolder.appendingPathComponent("\(item.filename).merge-meta.json")
            try? FileManager.default.removeItem(at: legacyMeta)
        }
    }

    // MARK: - URL Probe (supports RFC 5987 filename* + redirects)

    public struct ProbeInfo {
        public var contentLength: Int64
        public var supportsRanges: Bool
        public var etag: String?
        public var suggestedFilename: String?
        public var finalURL: URL?
    }

    private func ensureDiskSpace(for item: DownloadItem) throws {
        guard item.totalBytes > 0 else { return }
        let values = try? item.destinationFolder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let available = values?.volumeAvailableCapacityForImportantUsage, available > 0 else { return }
        let required = item.totalBytes - item.downloadedBytes + 32 * 1024 * 1024
        guard Int64(available) >= required else {
            throw DownloadError.insufficientDiskSpace(required: required, available: Int64(available))
        }
    }

    private func probe(item: DownloadItem) async throws -> ProbeInfo {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.connectionProxyDictionary = [:]
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        var response: HTTPURLResponse?
        var finalURL: URL?

        func applyHeaders(_ req: inout URLRequest) {
            req.setValue(item.userAgent ?? Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("*/*", forHTTPHeaderField: "Accept")
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            if let ref = item.referer, !ref.isEmpty { req.setValue(ref, forHTTPHeaderField: "Referer") }
            if let cookies = item.cookies, !cookies.isEmpty { req.setValue(cookies, forHTTPHeaderField: "Cookie") }
        }

        // Attempt 1: HEAD
        var headReq = URLRequest(url: item.url)
        headReq.httpMethod = "HEAD"
        applyHeaders(&headReq)
        if let (_, res) = try? await session.data(for: headReq),
           let httpRes = res as? HTTPURLResponse,
           (200...299).contains(httpRes.statusCode) {
            response = httpRes
            finalURL = httpRes.url
        }

        // Attempt 2: header-only GET with Range: bytes=0-0
        if response == nil {
            var getReq = URLRequest(url: item.url)
            getReq.httpMethod = "GET"
            getReq.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            applyHeaders(&getReq)
            if let httpRes = await headerOnlyResponse(for: getReq, session: session) {
                response = httpRes
                finalURL = httpRes.url
            }
        }

        guard let http = response else {
            return ProbeInfo(contentLength: -1, supportsRanges: false)
        }

        if http.statusCode == 403 || http.statusCode == 410 {
            let msg = HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw DownloadError.httpError(statusCode: http.statusCode, message: "Download link expired or denied (\(msg)). Refresh the link to resume.")
        }

        var len: Int64 = -1
        if let cl = http.value(forHTTPHeaderField: "Content-Length"), let parsed = Int64(cl) {
            len = parsed
        }
        if let cr = http.value(forHTTPHeaderField: "Content-Range"),
           let totalStr = cr.components(separatedBy: "/").last,
           let total = Int64(totalStr) {
            len = total
        }

        var supportsRanges = (http.statusCode == 206)
        if !supportsRanges && (http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased().contains("bytes") ?? false) {
            var rangeCheck = URLRequest(url: finalURL ?? item.url)
            rangeCheck.httpMethod = "GET"
            rangeCheck.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            applyHeaders(&rangeCheck)
            if let rangeHttp = await headerOnlyResponse(for: rangeCheck, session: session), rangeHttp.statusCode == 206 {
                supportsRanges = true
            }
        }

        let etag = http.value(forHTTPHeaderField: "ETag")
        let filename = Self.parseContentDispositionFilename(http.value(forHTTPHeaderField: "Content-Disposition"))

        return ProbeInfo(
            contentLength: len,
            supportsRanges: supportsRanges,
            etag: etag,
            suggestedFilename: filename,
            finalURL: finalURL
        )
    }

    public static func parseContentDispositionFilename(_ header: String?) -> String? {
        guard let cd = header, !cd.isEmpty else { return nil }
        // RFC 5987: filename*=UTF-8''my%20file.zip
        if let range = cd.range(of: "filename\\*=[A-Za-z0-9-]+''([^;]+)", options: [.regularExpression, .caseInsensitive]) {
            let sub = String(cd[range])
            if let quotes = sub.range(of: "''") {
                let encoded = String(sub[quotes.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                return encoded.removingPercentEncoding ?? encoded
            }
        }
        if let range = cd.range(of: "filename=\"([^\"]+)\"", options: [.regularExpression, .caseInsensitive]) {
            let sub = String(cd[range])
            return sub.dropFirst("filename=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        if let range = cd.range(of: "filename=([^;]+)", options: [.regularExpression, .caseInsensitive]) {
            let sub = String(cd[range])
            return sub.dropFirst("filename=".count).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private func headerOnlyResponse(for request: URLRequest, session: URLSession) async -> HTTPURLResponse? {
        do {
            let (stream, response) = try await session.bytes(for: request)
            withExtendedLifetime(stream) {}
            return response as? HTTPURLResponse
        } catch {
            return nil
        }
    }

    // MARK: - Persistence & Telemetry

    private static var defaultUserAgent: String {
        let ver = BrowserBridgeServer.appVersion
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Netwich/\(ver) Safari/537.36"
    }

    private func saveMetadata(for item: DownloadItem) {
        guard item.status != .completed else { return }
        let meta = DownloadMeta(
            id: item.id,
            url: item.url,
            filename: item.filename,
            destinationPath: item.destinationFolder.path,
            totalBytes: item.totalBytes,
            etag: item.etag,
            chunks: item.snapshotChunks(),
            supportsRanges: item.supportsRanges
        )
        persistenceQueue.async {
            guard item.status != .completed else { return }
            if let data = try? JSONEncoder().encode(meta) {
                try? data.write(to: item.metaFileURL, options: .atomic)
            }
        }
    }

    private var historyFileURL: URL {
        if let customHistoryFileURL {
            return customHistoryFileURL
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let netwichDir = appSupport.appendingPathComponent("Netwich", isDirectory: true)
        let legacyMergeDir = appSupport.appendingPathComponent("Merge", isDirectory: true)
        let legacyHistory = legacyMergeDir.appendingPathComponent("downloads_history.json")
        let netwichHistory = netwichDir.appendingPathComponent("downloads_history.json")

        try? FileManager.default.createDirectory(at: netwichDir, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: legacyHistory.path) && !FileManager.default.fileExists(atPath: netwichHistory.path) {
            try? FileManager.default.copyItem(at: legacyHistory, to: netwichHistory)
        }
        return netwichHistory
    }

    public func saveHistory() {
        managerLock.lock()
        let records = downloads.values.map { item -> DownloadRecord in
            DownloadRecord(
                id: item.id,
                url: item.url,
                filename: item.filename,
                destinationFolder: item.destinationFolder.path,
                totalBytes: item.totalBytes,
                downloadedBytes: item.downloadedBytes,
                statusTitle: item.status.title,
                isCompleted: item.status == .completed,
                addedDate: item.addedDate,
                completionDate: item.completionDate,
                chunks: item.snapshotChunks(),
                etag: item.etag,
                supportsRanges: item.supportsRanges,
                expectedChecksum: item.expectedChecksum,
                verifiedChecksum: item.verifiedChecksum,
                linkPolicy: item.linkPolicy,
                averageSpeedBytesPerSec: item.averageSpeedBytesPerSec,
                stolenSplits: item.stolenSplits
            )
        }
        managerLock.unlock()

        let fileURL = historyFileURL
        persistenceQueue.async {
            if let data = try? JSONEncoder().encode(records) {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }

    private func restoreSavedDownloads() {
        if let data = try? Data(contentsOf: historyFileURL),
           let records = try? JSONDecoder().decode([DownloadRecord].self, from: data) {
            managerLock.lock()
            for record in records {
                let folder = URL(fileURLWithPath: record.destinationFolder)
                let item = DownloadItem(
                    id: record.id,
                    url: record.url,
                    filename: record.filename,
                    destinationFolder: folder,
                    expectedChecksum: record.expectedChecksum,
                    linkPolicy: record.linkPolicy ?? .allLinks
                )
                item.totalBytes = record.totalBytes
                item.downloadedBytes = record.downloadedBytes
                item.addedDate = record.addedDate
                item.completionDate = record.completionDate
                item.chunks = record.chunks
                item.etag = record.etag
                item.supportsRanges = record.supportsRanges ?? false
                item.verifiedChecksum = record.verifiedChecksum
                item.averageSpeedBytesPerSec = record.averageSpeedBytesPerSec ?? 0
                item.stolenSplits = record.stolenSplits ?? 0
                item.status = record.isCompleted ? .completed : .paused
                downloads[item.id] = item
            }
            managerLock.unlock()
            return
        }
    }

    private func updateSpeeds() {
        var anyActive = false
        managerLock.lock()
        for item in downloads.values {
            if item.status == .downloading {
                anyActive = true
                let previous = lastRecordedBytes[item.id] ?? item.downloadedBytes
                let current = item.downloadedBytes
                let rawDelta = Double(max(0, current - previous))
                // EWMA smoothing keeps speed & ETA calm and readable instead of bouncing wildly.
                item.speedBytesPerSec = item.speedBytesPerSec == 0
                    ? rawDelta
                    : (0.45 * rawDelta + 0.55 * item.speedBytesPerSec)
                lastRecordedBytes[item.id] = current
            } else {
                item.speedBytesPerSec = 0
            }
        }
        managerLock.unlock()
        if anyActive {
            notifyChange()
        }
    }

    private func getCandidateInterfaces(for policy: DownloadLinkPolicy) -> [String] {
        switch policy {
        case .pinned(let iface):
            return [iface]
        case .unmeteredOnly:
            if let sched = scheduler {
                let unmetered = sched.snapshot()
                    .filter { $0.tier > .down && $0.isEnabled && $0.role != .disabled && !$0.isMetered && !$0.isCapped }
                    .map { $0.id.name }
                if !unmetered.isEmpty { return unmetered }
            }
        case .allLinks:
            break
        }

        if let sched = scheduler {
            let active = sched.snapshot()
                .filter { $0.tier > .down && $0.isEnabled && $0.role != .disabled && !$0.isCapped }
                .sorted { $0.weightMbps > $1.weightMbps }
                .map { $0.id.name }
            if !active.isEmpty { return active }
        }

        let addresses = InterfaceScanner.scan()
        return addresses
            .filter { !InterfaceScanner.isVirtual($0.key) && InterfaceScanner.hasRoutableAddress($0.value) }
            .map(\.key)
            .sorted()
    }

    private func notifyChange(force: Bool = false) {
        managerLock.lock()
        let now = Date()
        let elapsed = now.timeIntervalSince(lastNotifyTime)

        if force || elapsed >= 0.25 {
            lastNotifyTime = now
            notifyPending = false
            let items = Array(downloads.values).sorted { $0.addedDate > $1.addedDate }
            managerLock.unlock()

            DispatchQueue.main.async { [weak self] in
                self?.onDownloadsChanged?(items)
            }
        } else {
            if !notifyPending {
                notifyPending = true
                managerLock.unlock()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.notifyChange(force: true)
                }
            } else {
                managerLock.unlock()
            }
        }
    }
}
