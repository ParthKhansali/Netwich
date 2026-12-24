import XCTest
@testable import MergeKit

final class FeatureTests: XCTestCase {

    // MARK: - RoutingPolicy

    func testLocalAndPrivateBypass() {
        let policy = RoutingPolicy(mode: .stack)
        XCTAssertEqual(policy.evaluate(host: "localhost").decision, .direct)
        XCTAssertEqual(policy.evaluate(host: "127.0.0.1").decision, .direct)
        XCTAssertEqual(policy.evaluate(host: "printer.local").decision, .direct)
        XCTAssertEqual(policy.evaluate(host: "192.168.1.1").decision, .direct)
        XCTAssertEqual(policy.evaluate(host: "10.0.0.5").decision, .direct)
        XCTAssertEqual(policy.evaluate(host: "172.16.10.2").decision, .direct)
        XCTAssertEqual(policy.evaluate(host: "captive.apple.com").decision, .direct)
        XCTAssertEqual(policy.evaluate(host: "example.com").decision, .stack)
    }

    func testIndiaBankingAndVideoCallPresetsPinPrimary() {
        let policy = RoutingPolicy(mode: .stack, rules: RulePreset.indiaBanking.rules + RulePreset.videoCalls.rules)
        XCTAssertEqual(policy.evaluate(host: "netbanking.hdfcbank.com").decision, .primary)
        XCTAssertEqual(policy.evaluate(host: "www.irctc.co.in").decision, .primary)
        XCTAssertEqual(policy.evaluate(host: "api.razorpay.com").decision, .primary)
        XCTAssertEqual(policy.evaluate(host: "meet.google.com").decision, .primary)
        XCTAssertEqual(policy.evaluate(host: "us05web.zoom.us").decision, .primary)
    }

    func testSoftwareUpdateBlockRule() {
        let policy = RoutingPolicy(mode: .stack, rules: RulePreset.softwareUpdates.rules)
        XCTAssertEqual(policy.evaluate(host: "swcdn.apple.com").decision, .block)
        XCTAssertEqual(policy.evaluate(host: "apple.com").decision, .stack)
    }

    func testStickyHostAffinityAndExpiry() {
        var now = Date(timeIntervalSince1970: 1_700_000_000)
        let policy = RoutingPolicy(mode: .sticky, rules: [], stickyTTL: 60, now: { now })
        policy.recordSticky(host: "api.example.co.in", link: LinkID("en5"))
        XCTAssertEqual(policy.evaluate(host: "www.example.co.in").decision, .pin(LinkID("en5")))

        now = now.addingTimeInterval(61)
        XCTAssertEqual(policy.evaluate(host: "www.example.co.in").decision, .stack)
    }

    // MARK: - Scheduler Roles, Data Saver & Capped Links

    func testFailoverPrefersPrimaryRoleAndFallsBackToBackup() {
        let scheduler = Scheduler()
        scheduler.setCandidates([
            LinkCandidate(id: LinkID("en0"), kind: .wifi, supportsV4: true, supportsV6: true, role: .primary),
            LinkCandidate(id: LinkID("en5"), kind: .cellular, supportsV4: true, supportsV6: true, role: .backup)
        ])

        for _ in 0..<10 {
            XCTAssertEqual(scheduler.acquire(.v4, avoiding: [], mode: .failover), LinkID("en0"))
        }

        for _ in 0..<3 {
            scheduler.probeResult(LinkID("en0"), ok: false)
        }
        XCTAssertEqual(scheduler.acquire(.v4, avoiding: [], mode: .failover), LinkID("en5"))
    }

    func testDataSaverAvoidsMeteredLinkUntilPrimaryDown() {
        let scheduler = Scheduler()
        scheduler.setCandidates([
            LinkCandidate(id: LinkID("en0"), kind: .wifi, supportsV4: true, supportsV6: true, isMetered: false),
            LinkCandidate(id: LinkID("en5"), kind: .cellular, supportsV4: true, supportsV6: true, isMetered: true)
        ])

        for _ in 0..<10 {
            XCTAssertEqual(scheduler.acquire(.v4, avoiding: [], mode: .dataSaver), LinkID("en0"))
        }
        scheduler.setEnabled(LinkID("en0"), false)
        XCTAssertEqual(scheduler.acquire(.v4, avoiding: [], mode: .dataSaver), LinkID("en5"))
    }

    func testCappedLinkIsSkippedWhenAnotherExists() {
        let scheduler = Scheduler()
        scheduler.setCandidates([
            LinkCandidate(id: LinkID("en0"), kind: .wifi, supportsV4: true, supportsV6: true, isCapped: false),
            LinkCandidate(id: LinkID("en5"), kind: .cellular, supportsV4: true, supportsV6: true, isCapped: true)
        ])

        for _ in 0..<10 {
            XCTAssertEqual(scheduler.acquire(.v4, avoiding: [], mode: .stack), LinkID("en0"))
        }
    }

    func testAcquireSpecificBalancesRelease() {
        let scheduler = Scheduler()
        scheduler.setCandidates([
            LinkCandidate(id: LinkID("en0"), kind: .wifi, supportsV4: true, supportsV6: true)
        ])
        XCTAssertEqual(scheduler.acquireSpecific(LinkID("en0"), family: .v4), LinkID("en0"))
        XCTAssertEqual(scheduler.activeFlowCount(), 1)
        scheduler.release(LinkID("en0"), family: .v4)
        XCTAssertEqual(scheduler.activeFlowCount(), 0)
    }

    // MARK: - DataUsageTracker

    func testDataUsageThresholdsAndReset() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("usage-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let box = LockedBox<[Int]>([])
        let tracker = DataUsageTracker(fileURL: tmp)
        tracker.onCapThreshold = { _, pct, _, _ in box.mutate { $0.append(pct) } }
        tracker.setConfig(.init(isMetered: true, dailyCapMB: 1), for: "en5")

        tracker.record(link: "en5", bytes: 850_000)
        XCTAssertEqual(box.value, [80])
        XCTAssertFalse(tracker.isCapped(link: "en5"))

        tracker.record(link: "en5", bytes: 200_000)
        XCTAssertEqual(box.value, [80, 100])
        XCTAssertTrue(tracker.isCapped(link: "en5"))

        tracker.resetToday(for: "en5")
        XCTAssertFalse(tracker.isCapped(link: "en5"))
        XCTAssertEqual(tracker.todayBytes(for: "en5"), 0)
    }

    // MARK: - DNSResolver Wire Codec

    func testDNSWireEncodeAndDecodeA() {
        let query = DNSResolver.encodeQuery(host: "example.com", qtype: 1, id: 0xABCD)
        XCTAssertNotNil(query)
        XCTAssertEqual(query?[0], 0xAB)
        XCTAssertEqual(query?[1], 0xCD)

        // Synthetic DNS response with pointer name (0xC0 0x0C), A record 93.184.216.34, TTL 120
        var resp: [UInt8] = [
            0xAB, 0xCD, 0x81, 0x80,
            0x00, 0x01, 0x00, 0x01,
            0x00, 0x00, 0x00, 0x00,
            // Question: example.com A IN
            0x07, 101, 120, 97, 109, 112, 108, 101,
            0x03, 99, 111, 109,
            0x00, 0x00, 0x01, 0x00, 0x01,
            // Answer: pointer to offset 12, A, IN, TTL=120, len=4, 93.184.216.34
            0xC0, 0x0C, 0x00, 0x01, 0x00, 0x01,
            0x00, 0x00, 0x00, 0x78,
            0x00, 0x04,
            93, 184, 216, 34
        ]
        let decoded = DNSResolver.decodeAddresses(from: Data(resp))
        XCTAssertEqual(decoded?.0, ["93.184.216.34"])
        XCTAssertEqual(decoded?.1, 120)
        resp.removeAll()
    }

    func testIPLiteralDetection() {
        XCTAssertTrue(DNSResolver.isIPLiteral("1.1.1.1"))
        XCTAssertTrue(DNSResolver.isIPLiteral("2606:4700:4700::1111"))
        XCTAssertTrue(DNSResolver.isIPLiteral("[::1]"))
        XCTAssertFalse(DNSResolver.isIPLiteral("github.com"))
    }

    // MARK: - Dynamic Work Stealing & Download Helpers

    func testDynamicWorkStealingPreservesContiguousCoverage() {
        let total: Int64 = 20 * 1024 * 1024
        let item = DownloadItem(
            url: URL(string: "https://example.com/big.iso")!,
            destinationFolder: FileManager.default.temporaryDirectory
        )
        item.totalBytes = total
        item.chunks = [
            ChunkState(id: 0, startByte: 0, endByte: 10 * 1024 * 1024 - 1, downloadedBytes: 10 * 1024 * 1024, isCompleted: true),
            ChunkState(id: 1, startByte: 10 * 1024 * 1024, endByte: total - 1, downloadedBytes: 1 * 1024 * 1024, isCompleted: false)
        ]

        let stolen = item.stealHalfOfLargestRemainingChunk(minSplitBytes: 2 * 1024 * 1024)
        XCTAssertNotNil(stolen)
        XCTAssertEqual(item.stolenSplits, 1)
        XCTAssertTrue(DownloadItem.validateCoverage(chunks: item.snapshotChunks(), totalBytes: total))

        // Steal a second time and verify coverage remains exact
        let stolen2 = item.stealHalfOfLargestRemainingChunk(minSplitBytes: 2 * 1024 * 1024)
        XCTAssertNotNil(stolen2)
        XCTAssertTrue(DownloadItem.validateCoverage(chunks: item.snapshotChunks(), totalBytes: total))
    }

    func testRFC5987ContentDispositionParsing() {
        let rfc = "attachment; filename=\"fallback.zip\"; filename*=UTF-8''my%20report%202026.pdf"
        XCTAssertEqual(DownloadManager.parseContentDispositionFilename(rfc), "my report 2026.pdf")
        XCTAssertEqual(DownloadManager.parseContentDispositionFilename("attachment; filename=\"archive.tar.gz\""), "archive.tar.gz")
    }

    func testSHA256Computation() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hash-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("hello".utf8).write(to: url)
        XCTAssertEqual(
            DownloadManager.computeHash(of: url, md5: false),
            "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
        )
        XCTAssertEqual(
            DownloadManager.computeHash(of: url, md5: true),
            "5d41402abc4b2a76b9719d911017c592"
        )
    }

    func testBrowserBridgeModeEndpoint() throws {
        let manager = DownloadManager(defaultDestination: FileManager.default.temporaryDirectory)
        let bridge = BrowserBridgeServer(downloadManager: manager)
        let exp = expectation(description: "mode updated")
        bridge.modeHandler = { mode in
            XCTAssertEqual(mode, .failover)
            exp.fulfill()
        }
        XCTAssertTrue(bridge.start())
        defer { bridge.stop() }
        guard let port = bridge.activePort else {
            XCTFail("no bridge port")
            return
        }
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mode")!)
        req.httpMethod = "POST"
        req.httpBody = Data(#"{"mode":"failover"}"#.utf8)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        URLSession.shared.dataTask(with: req).resume()
        wait(for: [exp], timeout: 3.0)
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T
    init(_ value: T) { self.storage = value }
    var value: T {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
    func mutate(_ fn: (inout T) -> Void) {
        lock.lock()
        fn(&storage)
        lock.unlock()
    }
}
