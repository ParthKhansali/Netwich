import AppKit
import Foundation
import MergeKit
import Observation
import ServiceManagement
import UserNotifications

@MainActor
@Observable
public final class AppState {
    public enum Phase: Equatable {
        case idle
        case activating
        case on
        case failed(String)
    }

    // MARK: - Connection & Policy State

    public var phase: Phase = .idle
    public var candidates: [LinkCandidate] = []
    public var disabledLinks: Set<String> = []
    public var manualWeights: [String: Double] = [:]
    public var linkRoles: [String: LinkRole] = [:]

    public var mode: AggregationMode = .stack {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "aggregationMode")
            routingPolicy.mode = mode
            refreshLinkRows()
            syncBridgeCache()
        }
    }

    public var dnsProvider: DNSProvider = .system {
        didSet {
            UserDefaults.standard.set(dnsProvider.rawValue, forKey: "dnsProvider")
            dnsResolver.provider = dnsProvider
        }
    }

    public var alsoSetHTTPProxy: Bool = false {
        didSet { UserDefaults.standard.set(alsoSetHTTPProxy, forKey: "alsoSetHTTPProxy") }
    }

    public var showSpeedInMenuBar: Bool = true {
        didSet { UserDefaults.standard.set(showSpeedInMenuBar, forKey: "showSpeedInMenuBar") }
    }

    public var notificationsEnabled: Bool = true {
        didSet { UserDefaults.standard.set(notificationsEnabled, forKey: "notificationsEnabled") }
    }

    public var keepRunningOnClose: Bool = true {
        didSet { UserDefaults.standard.set(keepRunningOnClose, forKey: "keepRunningOnClose") }
    }

    public var autoTetherEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(autoTetherEnabled, forKey: "autoTetherEnabled")
            autoTether.setAutoEnabled(autoTetherEnabled)
        }
    }

    public var autoCategorize: Bool = false {
        didSet {
            UserDefaults.standard.set(autoCategorize, forKey: "autoCategorize")
            downloadManager.autoCategorize = autoCategorize
        }
    }

    public var maxConcurrentDownloads: Int = 3 {
        didSet {
            UserDefaults.standard.set(maxConcurrentDownloads, forKey: "maxConcurrentDownloads")
            downloadManager.maxConcurrentDownloads = maxConcurrentDownloads
        }
    }

    /// 0 means unlimited.
    public var speedLimitBytesPerSec: Int64 = 0 {
        didSet {
            UserDefaults.standard.set(Double(speedLimitBytesPerSec), forKey: "speedLimitBytesPerSec")
            downloadManager.setSpeedLimit(bytesPerSec: speedLimitBytesPerSec)
        }
    }

    public var rules: [DomainRule] = [] {
        didSet {
            routingPolicy.rules = rules
            persistRules()
        }
    }

    // MARK: - Downloads

    public var downloads: [DownloadItem] = []
    public var defaultConcurrency: Int = 8 {
        didSet {
            UserDefaults.standard.set(defaultConcurrency, forKey: "defaultConcurrency")
            downloadManager.defaultConcurrency = defaultConcurrency
        }
    }
    public var defaultDestinationFolder: URL {
        didSet {
            UserDefaults.standard.set(defaultDestinationFolder.path, forKey: "destinationFolder")
            downloadManager.defaultDestination = defaultDestinationFolder
        }
    }

    // MARK: - Settings

    public var launchAtLogin: Bool = LaunchAtLogin.isEnabled

    public func isBrowserExtensionConnected(id: String, family: String) -> Bool {
        guard isExtensionConnected else { return false }
        if connectedExtensionClients.contains(id) { return true }
        if family == "chromium" && connectedExtensionClients.contains("chromium") { return true }
        if connectedExtensionClients.isEmpty && family == "chromium" { return true }
        return false
    }

    // MARK: - Live Telemetry

    public var totalProxyBytesIn: UInt64 = 0
    public var totalProxyBytesOut: UInt64 = 0
    public var activeConnectionsCount: Int = 0
    public var blockedConnectionsCount: UInt64 = 0
    public var currentDownloadSpeedBytesPerSec: Double = 0
    public var currentUploadSpeedBytesPerSec: Double = 0
    public var peakSpeedBytesPerSec: Double = 0
    public var totalBytesRoutedToday: UInt64 = 0
    public var adapterSpeeds: [String: Double] = [:]
    public var adapterTotalRx: [String: UInt64] = [:]
    public var adapterFlows: [String: Int] = [:]
    public var activeFlows: [ActiveFlowInfo] = []
    public var usageHistory: [DataUsageTracker.DailyBucket] = []
    public var speedHistory: [Double] = Array(repeating: 0, count: 60)
    public var uploadHistory: [Double] = Array(repeating: 0, count: 60)

    // MARK: - Diagnostics & Setup

    public var setup: PermissionCenter
    public var browserBridgePort: UInt16?
    public var isExtensionConnected = false
    public var connectedExtensionClients: Set<String> = []
    public var localProxyPort: UInt16 = 1080
    public var proxyError: String?
    public var benchmarkPhase: BenchmarkPhase = .idle
    public var diagnostics: [AdapterDiagnostic] = []
    public var isRunningDiagnostics = false
    public var toastMessage: String?
    public var tetherState: AutoTetherState = .disabled

    // MARK: - Engines

    public let scheduler = Scheduler()
    public let routingPolicy = RoutingPolicy()
    public let dnsResolver = DNSResolver()
    public let usageTracker = DataUsageTracker()
    public let downloadManager = DownloadManager.shared
    @ObservationIgnored public let autoTether: AutoTetherManager
    private let inventory = LinkInventory()
    private let systemProxy = SystemProxyManager()
    @ObservationIgnored private let prober: LinkProber
    private var localProxy: LocalProxyServer?
    private var browserBridge: BrowserBridgeServer?
    private var wakeObserver: NSObjectProtocol?
    private let statusCache = BridgeStatusCache()

    private var poller: Timer?
    private var lastBytesIn: UInt64 = 0
    private var lastBytesOut: UInt64 = 0
    private var lastRxByAdapter: [String: UInt64] = [:]
    private var didBootstrap = false

    public init() {
        let ud = UserDefaults.standard
        let savedFolder = ud.string(forKey: "destinationFolder").map { URL(fileURLWithPath: $0) }
        let fallbackFolder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        self.defaultDestinationFolder = savedFolder ?? fallbackFolder

        let savedConcurrency = ud.integer(forKey: "defaultConcurrency")
        self.defaultConcurrency = savedConcurrency == 0 ? 8 : savedConcurrency
        let savedMaxDL = ud.integer(forKey: "maxConcurrentDownloads")
        self.maxConcurrentDownloads = savedMaxDL == 0 ? 3 : savedMaxDL
        self.speedLimitBytesPerSec = Int64(max(0, ud.double(forKey: "speedLimitBytesPerSec")))
        self.autoCategorize = ud.bool(forKey: "autoCategorize")
        self.alsoSetHTTPProxy = ud.bool(forKey: "alsoSetHTTPProxy")
        if ud.object(forKey: "showSpeedInMenuBar") != nil {
            self.showSpeedInMenuBar = ud.bool(forKey: "showSpeedInMenuBar")
        }
        if ud.object(forKey: "notificationsEnabled") != nil {
            self.notificationsEnabled = ud.bool(forKey: "notificationsEnabled")
        }
        if ud.object(forKey: "keepRunningOnClose") != nil {
            self.keepRunningOnClose = ud.bool(forKey: "keepRunningOnClose")
        }
        let savedAutoTether = ud.object(forKey: "autoTetherEnabled") == nil ? true : ud.bool(forKey: "autoTetherEnabled")
        self.autoTetherEnabled = savedAutoTether
        self.autoTether = AutoTetherManager(autoEnabled: savedAutoTether)
        if let rawMode = ud.string(forKey: "aggregationMode"), let parsed = AggregationMode(rawValue: rawMode) {
            self.mode = parsed
        }
        if let rawDNS = ud.string(forKey: "dnsProvider"), let parsed = DNSProvider(rawValue: rawDNS) {
            self.dnsProvider = parsed
        }
        if let savedDisabled = ud.array(forKey: "disabledLinks") as? [String] {
            self.disabledLinks = Set(savedDisabled)
        }
        if let savedWeights = ud.dictionary(forKey: "manualWeights") as? [String: Double] {
            self.manualWeights = savedWeights
        }
        if let savedRoles = ud.dictionary(forKey: "linkRoles") as? [String: String] {
            var roles: [String: LinkRole] = [:]
            for (k, v) in savedRoles {
                if let r = LinkRole(rawValue: v) { roles[k] = r }
            }
            self.linkRoles = roles
        }

        self.rules = Self.loadRules()
        self.setup = PermissionCenter()
        self.prober = LinkProber(scheduler: scheduler, interval: 12)

        routingPolicy.mode = mode
        routingPolicy.rules = rules
        dnsResolver.provider = dnsProvider

        downloadManager.defaultDestination = defaultDestinationFolder
        downloadManager.defaultConcurrency = defaultConcurrency
        downloadManager.maxConcurrentDownloads = maxConcurrentDownloads
        downloadManager.autoCategorize = autoCategorize
        downloadManager.setSpeedLimit(bytesPerSec: speedLimitBytesPerSec)
        downloadManager.localProxyPort = localProxyPort
        downloadManager.setScheduler(scheduler)

        downloadManager.onDownloadsChanged = { [weak self] fresh in
            Task { @MainActor in self?.downloads = fresh }
        }
        downloadManager.onDownloadFinished = { [weak self] item in
            Task { @MainActor in
                self?.sendNotification(title: "Download Complete", body: item.filename)
                self?.showToast("Finished \(item.filename)")
            }
        }
        downloadManager.onDownloadFailed = { [weak self] item, reason in
            Task { @MainActor in
                self?.sendNotification(title: "Download Failed", body: "\(item.filename): \(reason)")
            }
        }
        usageTracker.onCapThreshold = { [weak self] link, pct, _, _ in
            Task { @MainActor in
                self?.sendNotification(
                    title: pct >= 100 ? "Data Cap Reached (\(link))" : "Data Cap Warning (\(link))",
                    body: pct >= 100
                        ? "Netwich paused routing new traffic through \(link) to protect your data plan."
                        : "\(link) has used \(pct)% of today's daily cap."
                )
                self?.refreshLinkRows()
            }
        }

        inventory.onChange = { [weak self] fresh in
            Task { @MainActor in self?.ingest(fresh) }
        }
        inventory.start()

        autoTether.onStateChange = { [weak self] next in
            Task { @MainActor in
                guard let self else { return }
                self.tetherState = next
                await self.setup.refresh(tetherState: next)
            }
        }
        autoTether.onInterfaceReady = { [weak self] iface, ip, _ in
            Task { @MainActor in
                guard let self else { return }
                self.inventory.refresh()
                self.sendNotification(title: "USB Tether Connected", body: "\(iface) is live (\(ip)). Combining with active links.")
                self.showToast("USB tether connected (\(ip))")
            }
        }
        autoTether.onInterfaceRemoved = { [weak self] _ in
            Task { @MainActor in
                self?.inventory.refresh()
            }
        }

        downloads = downloadManager.allDownloads
        totalBytesRoutedToday = usageTracker.todayTotalBytes()
        usageHistory = usageTracker.history(days: 7)
        refreshLinkRows()
    }

    func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true

        requestNotificationPermissionIfBundled()
        startBrowserBridge()
        // Keep local SOCKS5 + HTTP proxy running even when system proxy is OFF so
        // accelerated multi-link downloads and CLI tools work without admin prompts.
        startLocalProxy()
        ingest(inventory.current)

        prober.onUpdate = { [weak self] in
            Task { @MainActor in self?.refreshLinkRows() }
        }
        prober.start()
        autoTether.start()
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.autoTether.handleSystemWake() }
            }
        }

        let proxy = systemProxy
        Task.detached(priority: .utility) { proxy.recoverStaleState() }

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateTelemetry() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        poller = timer

        setup.onCopyMessage = { [weak self] msg in
            Task { @MainActor in self?.showToast(msg) }
        }
        await setup.refresh(tetherState: tetherState)
    }

    // MARK: - Derived State

    public var isOn: Bool { phase == .on }
    public var isLocalProxyRunning: Bool { localProxy?.isServerRunning ?? false }

    public var errorMessage: String? {
        if case .failed(let message) = phase { return message }
        return proxyError
    }

    public var activeDownloadsCount: Int {
        downloads.filter { $0.status.isActive }.count
    }

    public var pausedDownloadsCount: Int {
        downloads.filter { $0.status == .paused }.count
    }

    public var failedDownloadsCount: Int {
        downloads.filter { $0.status.isFailed }.count
    }

    public var completedDownloadsCount: Int {
        downloads.filter { $0.status == .completed }.count
    }

    public var enabledLinkCount: Int {
        linkRows.filter { $0.enabled && $0.role != .disabled }.count
    }

    public var meteredLinkCount: Int {
        linkRows.filter(\.isMetered).count
    }

    public private(set) var linkRows: [LinkRow] = []

    public func refreshLinkRows() {
        let snapshot = scheduler.snapshot()
        let byID = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.id, $0) })

        let rows = candidates.map { candidate in
            let name = candidate.id.name
            let live = byID[candidate.id]
            let role = linkRoles[name] ?? .auto
            let enabled = !disabledLinks.contains(name) && role != .disabled
            let capCfg = usageTracker.config(for: name)
            let isCapped = usageTracker.isCapped(link: name)
            return LinkRow(
                id: candidate.id,
                kind: candidate.kind,
                tier: live?.tier ?? .up,
                enabled: enabled,
                role: role,
                downBytesPerSecond: adapterSpeeds[name] ?? 0,
                flows: adapterFlows[name] ?? live?.flows ?? 0,
                isLive: (isOn || activeDownloadsCount > 0) && enabled && !isCapped,
                totalBytes: adapterTotalRx[name] ?? live?.bytesIn ?? 0,
                todayBytes: usageTracker.todayBytes(for: name),
                measuredMbps: live?.measuredMbps ?? 0,
                weightMbps: live?.weightMbps ?? 0,
                rttMs: live?.rttMs ?? 0,
                isMetered: capCfg.isMetered,
                dailyCapMB: capCfg.dailyCapMB,
                isCapped: isCapped,
                capFraction: usageTracker.capFraction(for: name),
                lastError: live?.lastError
            )
        }

        if rows != linkRows { linkRows = rows }
    }

    // MARK: - Actions

    public func setOn(_ on: Bool) async {
        guard on != isOn, phase != .activating else { return }
        guard on else {
            await turnOff()
            return
        }

        phase = .activating
        proxyError = nil
        startLocalProxy()

        guard let proxy = localProxy, proxy.isServerRunning else {
            phase = .failed("The local proxy could not start. Port \(localProxyPort) may already be in use.")
            return
        }

        let manager = systemProxy
        let httpToo = alsoSetHTTPProxy
        let port = localProxyPort
        do {
            try await Task.detached(priority: .userInitiated) {
                try manager.enableProxy(
                    host: "127.0.0.1",
                    port: port,
                    alsoSetHTTPProxy: httpToo,
                    bypassDomains: RoutingPolicy.defaultBypassDomains
                )
            }.value

            phase = .on
            syncBridgeCache()
            ScopedRouteManager.shared.sync(interfaces: candidates.filter(\.isEnabled).map(\.id.name))
            showToast("System aggregation enabled (\(mode.title))")
            await setup.refresh()
        } catch {
            await Task.detached(priority: .utility) { _ = manager.disableProxy() }.value
            phase = .failed(error.localizedDescription)
            proxyError = error.localizedDescription
            syncBridgeCache()
        }
    }

    private func turnOff() async {
        phase = .activating
        ScopedRouteManager.shared.stop()
        let manager = systemProxy
        _ = await Task.detached(priority: .userInitiated) { manager.disableProxy() }.value
        // Keep localProxy alive in the background so chunked downloads still use all links!
        phase = .idle
        syncBridgeCache()
        showToast("System proxy restored. Multi-link downloads remain ready.")
    }

    public func setLink(_ id: LinkID, enabled: Bool) {
        if enabled {
            disabledLinks.remove(id.name)
            if linkRoles[id.name] == .disabled {
                linkRoles[id.name] = .auto
                persistRoles()
            }
        } else {
            disabledLinks.insert(id.name)
        }
        UserDefaults.standard.set(Array(disabledLinks), forKey: "disabledLinks")
        scheduler.setEnabled(id, enabled)
        ingest(candidates)
    }

    public func setRole(_ id: LinkID, _ role: LinkRole) {
        linkRoles[id.name] = role
        persistRoles()
        if role == .disabled {
            disabledLinks.insert(id.name)
        } else {
            disabledLinks.remove(id.name)
        }
        UserDefaults.standard.set(Array(disabledLinks), forKey: "disabledLinks")
        scheduler.setRole(id, role)
        ingest(candidates)
    }

    public func setWeight(_ id: LinkID, mbps: Double?) {
        if let mbps {
            manualWeights[id.name] = mbps
        } else {
            manualWeights.removeValue(forKey: id.name)
        }
        UserDefaults.standard.set(manualWeights, forKey: "manualWeights")
        scheduler.setManualWeight(id, mbps)
        ingest(candidates)
    }

    public func setCapConfig(link: String, isMetered: Bool, dailyCapMB: Int) {
        usageTracker.setConfig(.init(isMetered: isMetered, dailyCapMB: dailyCapMB), for: link)
        scheduler.setMetered(LinkID(link), isMetered)
        scheduler.setCapped(LinkID(link), usageTracker.isCapped(link: link))
        refreshLinkRows()
    }

    public func resetTodayUsage(for link: String? = nil) {
        usageTracker.resetToday(for: link)
        totalBytesRoutedToday = usageTracker.todayTotalBytes()
        usageHistory = usageTracker.history(days: 7)
        if let link {
            scheduler.setCapped(LinkID(link), false)
        } else {
            for c in candidates { scheduler.setCapped(c.id, false) }
        }
        refreshLinkRows()
        showToast(link == nil ? "Reset today's usage" : "Reset today's usage for \(link!)")
    }

    public func addRule(_ rule: DomainRule) {
        var list = rules
        list.append(rule)
        rules = list
        showToast("Added rule for \(rule.pattern)")
    }

    public func toggleRule(id: UUID) {
        var list = rules
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        list[idx].isEnabled.toggle()
        rules = list
    }

    public func deleteRule(id: UUID) {
        rules = rules.filter { $0.id != id }
    }

    public func applyPreset(_ preset: RulePreset) {
        var list = rules
        let existing = Set(list.map(\.pattern))
        var added = 0
        for r in preset.rules where !existing.contains(r.pattern) {
            list.append(r)
            added += 1
        }
        rules = list
        showToast(added > 0 ? "Added \(added) \(preset.title) rules" : "\(preset.title) rules already active")
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.set(enabled)
            launchAtLogin = LaunchAtLogin.isEnabled
        } catch {
            phase = .failed(error.localizedDescription)
        }
        Task { await setup.refresh() }
    }

    public func chooseDestinationFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Folder"
        panel.message = "Netwich saves new downloads here."
        if panel.runModal() == .OK, let url = panel.url {
            defaultDestinationFolder = url
        }
    }

    public func copyProxyCommand() {
        let cmd = "export ALL_PROXY=socks5h://127.0.0.1:\(localProxyPort) HTTP_PROXY=http://127.0.0.1:\(localProxyPort) HTTPS_PROXY=http://127.0.0.1:\(localProxyPort)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        showToast("Copied terminal proxy command")
    }

    public func showToast(_ message: String) {
        toastMessage = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if self.toastMessage == message {
                self.toastMessage = nil
            }
        }
    }

    // MARK: - Downloads

    public func addDownload(
        url: URL,
        customFilename: String? = nil,
        checksum: String? = nil,
        linkPolicy: DownloadLinkPolicy = .allLinks,
        concurrency: Int? = nil
    ) {
        downloadManager.addDownload(
            url: url,
            destinationFolder: defaultDestinationFolder,
            customFilename: customFilename,
            expectedChecksum: checksum,
            linkPolicy: linkPolicy,
            concurrency: concurrency ?? defaultConcurrency
        )
    }

    public func addBatchDownloads(urls: [URL], linkPolicy: DownloadLinkPolicy = .allLinks) {
        guard !urls.isEmpty else { return }
        _ = downloadManager.addBatch(urls: urls, destinationFolder: defaultDestinationFolder, linkPolicy: linkPolicy)
        showToast("Queued \(urls.count) download\(urls.count == 1 ? "" : "s")")
    }

    public func pauseDownload(_ id: UUID) { downloadManager.pauseDownload(id: id) }
    public func resumeDownload(_ id: UUID) { downloadManager.resumeDownload(id: id) }
    public func restartDownload(_ id: UUID) { downloadManager.restartDownload(id: id) }
    public func cancelDownload(_ id: UUID) { downloadManager.cancelDownload(id: id) }
    public func deleteDownload(_ id: UUID, removeFile: Bool = false) {
        downloadManager.deleteDownload(id: id, removeFile: removeFile)
    }
    public func clearCompletedDownloads() { downloadManager.clearCompleted() }
    public func refreshExpiredLink(_ id: UUID, newURL: URL) {
        downloadManager.refreshExpiredLink(id: id, newURL: newURL)
        showToast("Link updated, resuming from saved progress")
    }
    public func verifyChecksum(_ id: UUID, expected: String? = nil) {
        Task {
            if let result = await downloadManager.verifyChecksum(id: id, expected: expected) {
                if let match = result.matches {
                    showToast(match ? "Checksum verified" : "Checksum mismatch")
                } else {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result.hash, forType: .string)
                    showToast("SHA-256 copied to clipboard")
                }
            }
        }
    }

    public func pauseAllDownloads() {
        for item in downloads where item.status == .downloading || item.status == .probing || item.status == .queued {
            downloadManager.pauseDownload(id: item.id)
        }
    }

    public func resumeAllDownloads() {
        for item in downloads where item.status == .paused || item.status.isFailed {
            downloadManager.resumeDownload(id: item.id)
        }
    }

    public func deleteDownloads(_ ids: Set<UUID>, removeFiles: Bool = false) {
        for id in ids { downloadManager.deleteDownload(id: id, removeFile: removeFiles) }
    }

    public func pauseDownloads(_ ids: Set<UUID>) {
        for id in ids { downloadManager.pauseDownload(id: id) }
    }

    public func resumeDownloads(_ ids: Set<UUID>) {
        for id in ids { downloadManager.resumeDownload(id: id) }
    }

    public func restartDownloads(_ ids: Set<UUID>) {
        for id in ids { downloadManager.restartDownload(id: id) }
    }

    public func clearAllHistory(removeFiles: Bool = false) {
        for item in downloads where item.status == .completed {
            downloadManager.deleteDownload(id: item.id, removeFile: removeFiles)
        }
    }

    public func openDefaultDownloadFolder() {
        NSWorkspace.shared.open(defaultDestinationFolder)
    }

    public func openDownloadedFile(_ item: DownloadItem) {
        let url = item.destinationFileURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        }
    }

    public func revealInFinder(_ item: DownloadItem) {
        let url = item.destinationFileURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([item.destinationFolder])
        }
    }

    public func activateWindow() {
        if NSApplication.shared.activationPolicy() != .regular {
            NSApplication.shared.setActivationPolicy(.regular)
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        let mainWindows = NSApplication.shared.windows.filter {
            $0.canBecomeMain && $0.frameAutosaveName == "NetwichMainWindow"
        }
        let targets = mainWindows.isEmpty ? NSApplication.shared.windows.filter(\.canBecomeMain) : mainWindows
        for window in targets {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        DispatchQueue.main.async {
            NSApplication.shared.activate(ignoringOtherApps: true)
            for window in targets {
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    // MARK: - Diagnostics & Benchmark

    public func runDiagnostics() async {
        guard !isRunningDiagnostics else { return }
        isRunningDiagnostics = true
        defer { isRunningDiagnostics = false }

        let targets = linkRows.map { ($0.name, $0.displayName) }
        guard !targets.isEmpty else {
            diagnostics = []
            return
        }

        var next: [AdapterDiagnostic] = []
        await withTaskGroup(of: AdapterDiagnostic.self) { group in
            for (iface, name) in targets {
                group.addTask {
                    await NetworkDiagnostics.inspect(interface: iface, displayName: name)
                }
            }
            for await item in group {
                next.append(item)
            }
        }
        diagnostics = next.sorted { $0.interface < $1.interface }
        showToast("Diagnostics complete")
    }

    public func copyDiagnosticReport() {
        let report = NetworkDiagnostics.formatReport(mode: mode, dnsProvider: dnsProvider, diagnostics: diagnostics)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        showToast("Copied diagnostic report")
    }

    public func runBenchmark() async {
        guard case .running = benchmarkPhase else {
            let links = linkRows.filter { $0.enabled && $0.role != .disabled }
            guard !links.isEmpty else {
                benchmarkPhase = .failed("No active adapters to test. Connect Wi-Fi or plug in your phone first.")
                return
            }

            benchmarkPhase = .running(stage: "Preparing", progress: 0.05, currentSpeed: 0)
            var results: [String: Double] = [:]
            for (index, link) in links.enumerated() {
                benchmarkPhase = .running(
                    stage: "Measuring \(link.displayName) (\(link.name))",
                    progress: 0.12 + 0.58 * Double(index) / Double(links.count),
                    currentSpeed: 0
                )
                results[link.name] = await measure(interface: link.name)
            }

            benchmarkPhase = .running(stage: "Measuring stacked throughput", progress: 0.80, currentSpeed: 0)
            let combined = await measureStacked(links)
            let bestSingle = results.values.max() ?? 0
            let gain = bestSingle > 0 ? max(0, (combined - bestSingle) / bestSingle * 100) : 0

            benchmarkPhase = .completed(
                BenchmarkResult(adapterSpeeds: results, combinedSpeed: combined, speedGainPercent: gain)
            )
            return
        }
    }

    public func resetBenchmark() {
        benchmarkPhase = .idle
    }

    // MARK: - Lifecycle

    private var isCleaningUp = false

    public func connectUSBTether() {
        autoTether.connectNow()
    }

    public func disconnectUSBTether() {
        autoTether.disconnect()
    }

    public func cleanupOnQuit() {
        guard !isCleaningUp else { return }
        isCleaningUp = true
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        poller?.invalidate()
        poller = nil
        prober.stop()
        autoTether.stop()
        ScopedRouteManager.shared.stop()
        browserBridge?.stop()
        localProxy?.stop()
        usageTracker.flush()
        systemProxy.disableProxy()
    }

    // MARK: - Internals

    private func startBrowserBridge() {
        guard browserBridge == nil else { return }
        let bridge = BrowserBridgeServer(downloadManager: downloadManager)
        let cache = statusCache
        bridge.statusProvider = { cache.get() }
        bridge.modeHandler = { [weak self] nextMode in
            Task { @MainActor in
                self?.mode = nextMode
                self?.showToast("Switched to \(nextMode.title) from browser")
            }
        }
        bridge.openAppHandler = { [weak self] in
            DispatchQueue.main.async { self?.activateWindow() }
        }
        bridge.extensionFolderProvider = { family in
            PermissionCenter.extensionFolderURL(for: family)?.path
        }
        bridge.openExtensionsHandler = { browserID in
            guard let match = PermissionCenter.detectInstalledBrowsers().first(where: { $0.id == browserID }) else {
                return "unavailable"
            }
            switch PermissionCenter.openExtensionsTab(for: match) {
            case .openedDirectly: return "opened"
            case .permissionDenied: return "denied"
            case .unavailable: return "unavailable"
            case .failed: return "failed"
            }
        }
        bridge.onExtensionHeartbeat = { [weak self] _ in
            Task { @MainActor in
                if self?.isExtensionConnected == false {
                    self?.isExtensionConnected = true
                }
            }
        }
        bridge.onExtensionClientSeen = { [weak self] client in
            Task { @MainActor in
                guard let self else { return }
                self.isExtensionConnected = true
                self.connectedExtensionClients.insert(client)
            }
        }
        if bridge.start() {
            browserBridge = bridge
            browserBridgePort = bridge.activePort
        }
    }

    private func startLocalProxy() {
        guard localProxy == nil || localProxy?.isServerRunning == false else { return }
        let proxy = localProxy ?? LocalProxyServer(
            config: .init(port: localProxyPort),
            scheduler: scheduler,
            routingPolicy: routingPolicy,
            dnsResolver: dnsResolver,
            usageTracker: usageTracker
        )
        do {
            try proxy.start()
            localProxy = proxy
            proxyError = nil
        } catch {
            localProxy = proxy
            proxyError = error.localizedDescription
        }
    }

    private func ingest(_ fresh: [LinkCandidate]) {
        candidates = fresh.map { candidate in
            var copy = candidate
            let role = linkRoles[candidate.id.name] ?? .auto
            copy.role = role
            copy.isEnabled = !disabledLinks.contains(candidate.id.name) && role != .disabled
            copy.manualWeightMbps = manualWeights[candidate.id.name]
            let cap = usageTracker.config(for: candidate.id.name)
            copy.isMetered = cap.isMetered
            copy.isCapped = usageTracker.isCapped(link: candidate.id.name)
            return copy
        }
        scheduler.setCandidates(candidates)
        refreshLinkRows()
        if isOn {
            ScopedRouteManager.shared.sync(interfaces: candidates.filter(\.isEnabled).map(\.id.name))
        }
    }

    private func updateTelemetry() {
        let metrics = localProxy?.metrics
        let currentRx = metrics?.totalBytesIn ?? 0
        let currentTx = metrics?.totalBytesOut ?? 0

        let deltaRx = Double(currentRx >= lastBytesIn ? currentRx - lastBytesIn : 0)
        let deltaTx = Double(currentTx >= lastBytesOut ? currentTx - lastBytesOut : 0)
        let engineDown = downloads.reduce(0.0) { $0 + $1.speedBytesPerSec }

        let nextDown = max(deltaRx, engineDown)
        let nextUp = deltaTx
        if currentDownloadSpeedBytesPerSec != nextDown {
            currentDownloadSpeedBytesPerSec = nextDown
        }
        if currentUploadSpeedBytesPerSec != nextUp {
            currentUploadSpeedBytesPerSec = nextUp
        }
        if nextDown > peakSpeedBytesPerSec {
            peakSpeedBytesPerSec = nextDown
        }

        // Skip mutating @Observable chart arrays once history has drained to flat zero.
        if nextDown > 0 || speedHistory.contains(where: { $0 > 0 }) {
            push(&speedHistory, nextDown)
        }
        if nextUp > 0 || uploadHistory.contains(where: { $0 > 0 }) {
            push(&uploadHistory, nextUp)
        }

        lastBytesIn = currentRx
        lastBytesOut = currentTx
        if totalProxyBytesIn != currentRx { totalProxyBytesIn = currentRx }
        if totalProxyBytesOut != currentTx { totalProxyBytesOut = currentTx }

        let nextConns = metrics?.activeConnections ?? 0
        let nextBlocked = metrics?.blockedCount ?? 0
        if activeConnectionsCount != nextConns { activeConnectionsCount = nextConns }
        if blockedConnectionsCount != nextBlocked { blockedConnectionsCount = nextBlocked }

        let nextToday = usageTracker.todayTotalBytes()
        if totalBytesRoutedToday != nextToday {
            totalBytesRoutedToday = nextToday
            usageHistory = usageTracker.history(days: 7)
        }

        if let proxy = localProxy {
            let nextFlows = proxy.activeFlows(limit: 80)
            if activeFlows != nextFlows {
                activeFlows = nextFlows
            }
            let perLink = proxy.linkThroughput()
            var speeds: [String: Double] = [:]
            var flows: [String: Int] = [:]
            var totals: [String: UInt64] = [:]

            for (name, stats) in perLink {
                let previous = lastRxByAdapter[name] ?? stats.rx
                speeds[name] = stats.rx >= previous ? Double(stats.rx - previous) : 0
                flows[name] = stats.flows
                totals[name] = stats.rx
                lastRxByAdapter[name] = stats.rx
            }

            if adapterSpeeds != speeds { adapterSpeeds = speeds }
            if adapterFlows != flows { adapterFlows = flows }
            if adapterTotalRx != totals { adapterTotalRx = totals }
        }

        refreshLinkRows()
        syncBridgeCache()
    }

    private func syncBridgeCache() {
        statusCache.update(
            isOn: isOn,
            mode: mode.rawValue,
            speed: currentDownloadSpeedBytesPerSec,
            connections: activeConnectionsCount,
            linkCount: enabledLinkCount
        )
    }

    private func push(_ history: inout [Double], _ value: Double) {
        if history.isEmpty {
            history.append(value)
            return
        }
        history.removeFirst()
        history.append(value)
    }

    private func measure(interface: String) async -> Double {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let start = Date()
                let result = ProcessRunner.run(
                    "/usr/bin/curl",
                    [
                        "--interface", interface,
                        "--connect-timeout", "5",
                        "--max-time", "12",
                        "-o", "/dev/null",
                        "-s", "-w", "%{size_download}",
                        "https://speed.cloudflare.com/__down?bytes=8000000"
                    ],
                    timeout: 15
                )
                let bytes = Int64(result.output.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                let elapsed = max(0.25, Date().timeIntervalSince(start))
                continuation.resume(returning: bytes > 0 ? Double(bytes) / elapsed : 0)
            }
        }
    }

    private func measureStacked(_ links: [LinkRow]) async -> Double {
        await withTaskGroup(of: Double.self) { group in
            for link in links {
                group.addTask { [weak self] in
                    guard let self else { return 0 }
                    return await self.measure(interface: link.name)
                }
            }
            var total = 0.0
            for await value in group { total += value }
            return total
        }
    }

    // MARK: - Persistence helpers

    private func persistRoles() {
        var raw: [String: String] = [:]
        for (k, v) in linkRoles { raw[k] = v.rawValue }
        UserDefaults.standard.set(raw, forKey: "linkRoles")
    }

    private func persistRules() {
        if let data = try? JSONEncoder().encode(rules) {
            UserDefaults.standard.set(data, forKey: "routingRules.v1")
        }
    }

    private static func loadRules() -> [DomainRule] {
        if let data = UserDefaults.standard.data(forKey: "routingRules.v1"),
           let decoded = try? JSONDecoder().decode([DomainRule].self, from: data) {
            return decoded
        }
        return RulePreset.localDev.rules + RulePreset.indiaBanking.rules
    }

    private func requestNotificationPermissionIfBundled() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func sendNotification(title: String, body: String) {
        guard notificationsEnabled, Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }
}

// MARK: - Bridge status cache

final class BridgeStatusCache: @unchecked Sendable {
    private let lock = NSLock()
    private var data: [String: Any] = [
        "app": "netwich",
        "version": BrowserBridgeServer.appVersion,
        "connected": true,
        "isAggregating": false,
        "mode": AggregationMode.stack.rawValue,
        "speedBytesPerSec": 0.0,
        "activeConnections": 0,
        "linkCount": 0
    ]

    func update(isOn: Bool, mode: String, speed: Double, connections: Int, linkCount: Int) {
        lock.lock()
        defer { lock.unlock() }
        data = [
            "app": "netwich",
            "version": BrowserBridgeServer.appVersion,
            "connected": true,
            "isAggregating": isOn,
            "mode": mode,
            "speedBytesPerSec": speed,
            "activeConnections": connections,
            "linkCount": linkCount
        ]
    }

    func get() -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

// MARK: - Value types

public enum BenchmarkPhase: Equatable {
    case idle
    case running(stage: String, progress: Double, currentSpeed: Double)
    case completed(BenchmarkResult)
    case failed(String)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

public struct BenchmarkResult: Equatable {
    public var adapterSpeeds: [String: Double]
    public var combinedSpeed: Double
    public var speedGainPercent: Double

    public init(adapterSpeeds: [String: Double], combinedSpeed: Double, speedGainPercent: Double) {
        self.adapterSpeeds = adapterSpeeds
        self.combinedSpeed = combinedSpeed
        self.speedGainPercent = speedGainPercent
    }

    public var isAccelerated: Bool { speedGainPercent > 5 }
    public var bestSingleSpeed: Double { adapterSpeeds.values.max() ?? 0 }
}

public struct LinkRow: Identifiable, Equatable {
    public var id: LinkID
    public var kind: LinkKind
    public var tier: HealthTier
    public var enabled: Bool
    public var role: LinkRole
    public var downBytesPerSecond: Double
    public var flows: Int
    public var isLive: Bool
    public var totalBytes: UInt64
    public var todayBytes: UInt64
    public var measuredMbps: Double
    public var weightMbps: Double
    public var rttMs: Double
    public var isMetered: Bool
    public var dailyCapMB: Int
    public var isCapped: Bool
    public var capFraction: Double?
    public var lastError: String?

    public var name: String { id.name }

    public var displayName: String {
        if name.hasPrefix("feth") { return "Android USB Tether" }
        switch kind {
        case .wifi: return "Wi-Fi"
        case .wired: return "Ethernet"
        case .cellular: return "Cellular / Tether"
        case .other: return "Network"
        }
    }

    public var subtitle: String { name }

    public var healthLabel: String {
        if role == .disabled || !enabled { return "Off" }
        if isCapped { return "Cap Hit" }
        switch tier {
        case .up:
            if role == .backup { return "Standby" }
            if role == .primary { return isLive ? "Primary" : "Ready" }
            return isLive ? "Stacked" : "Ready"
        case .degraded: return "Unstable"
        case .down: return "Offline"
        }
    }

    public var isHealthy: Bool { enabled && role != .disabled && !isCapped && tier > .down }
}

// MARK: - Launch at login

enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static var requiresApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func set(_ enabled: Bool) throws {
        if enabled {
            if SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            }
        } else if SMAppService.mainApp.status == .enabled {
            try SMAppService.mainApp.unregister()
        }
    }
}
