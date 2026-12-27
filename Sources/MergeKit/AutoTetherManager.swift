import Darwin
import Foundation
import IOKit

/// Current state of zero-polling Android USB auto-tethering (`tetherkit-cli` -> `feth0`).
/// iPhone USB tethering works natively via macOS (`en5`/`en6`) and appears automatically
/// in `LinkInventory` without needing TetherKit.
public enum AutoTetherState: Equatable, Sendable {
    case unavailable(reason: String)
    case needsPermission(sudoersLine: String)
    case disabled
    case watching
    case detecting
    case connecting(detail: String)
    case connected(interface: String, ip: String, router: String, managedByNetwich: Bool)
    case error(message: String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .detecting, .connecting: return true
        default: return false
        }
    }

    public var shortLabel: String {
        switch self {
        case .unavailable: return "No Driver"
        case .needsPermission: return "Needs Setup"
        case .disabled: return "Off"
        case .watching: return "Watching USB"
        case .detecting: return "Checking USB"
        case .connecting: return "Connecting"
        case .connected: return "Connected"
        case .error: return "Check Cable"
        }
    }
}

/// Event-driven, zero-polling Android USB tethering controller for macOS.
///
/// Registers kernel-level IOKit matching notifications (`IOUSBHostDevice`) for USB
/// plug-in and unplug events on a background dispatch queue:
/// - 0 timers and 0 spawned subprocesses while no phone is plugged in (~0% idle CPU).
/// - When an Android phone connects or switches into USB tethering mode (which
///   re-enumerates on USB), runs a single debounced `tetherkit-cli --list` check.
/// - If an RNDIS device is present, launches `tetherkit-cli` via passwordless `sudo -n`,
///   waits for `feth0` with C `if_nametoindex`, requests DHCP, and ensures a Darwin
///   `-ifscope feth0` default route so Wi-Fi and USB tether run in parallel.
/// - On unplug, terminates the driver cleanly with no zombie process or stuck interface.
public final class AutoTetherManager: @unchecked Sendable {
    private static let tetherInterface = "feth0"
    private static let cliCandidates = ["/opt/homebrew/bin/tetherkit-cli", "/usr/local/bin/tetherkit-cli"]
    private static let ipconfigPath = "/usr/sbin/ipconfig"
    private static let killallPath = "/usr/bin/killall"
    private static let routePath = "/sbin/route"

    private let queue = DispatchQueue(label: "dev.parth.netwich.autotether", qos: .utility)
    private let lock = NSLock()

    private var _state: AutoTetherState = .disabled
    private var _autoEnabled: Bool
    private var cliPath: String?
    private var driverArgs: [String] = []
    private var canSudoRoute = false
    private var hasRequiredSudo = false

    private var notificationPort: IONotificationPortRef?
    private var addedIterator: io_iterator_t = 0
    private var rndisAddedIterator: io_iterator_t = 0
    private var removedIterator: io_iterator_t = 0
    private var debounceWork: DispatchWorkItem?
    private var unplugWork: DispatchWorkItem?
    private var driverProcess: Process?
    private var driverPID: Int32?
    private var ownsDriver = false
    private var stopped = false
    private var userPausedSession = false
    private var settleAttempt = 0
    /// Bounded retry schedule used only after launch, wake, or USB attach events.
    /// Zero timers run while idle/unplugged.
    private static let settleDelays: [TimeInterval] = [0.35, 2.0, 4.0, 8.0, 14.0]

    /// Called on an arbitrary queue whenever tether state changes.
    public var onStateChange: ((AutoTetherState) -> Void)?
    /// Called on an arbitrary queue when `feth0` finishes DHCP and is ready to join `LinkInventory`.
    public var onInterfaceReady: ((String, String, String) -> Void)?
    /// Called on an arbitrary queue when `feth0` disconnects or stops.
    public var onInterfaceRemoved: ((String) -> Void)?

    public init(autoEnabled: Bool = true) {
        self._autoEnabled = autoEnabled
    }

    public var state: AutoTetherState {
        lock.lock()
        defer { lock.unlock() }
        return _state
    }

    public var isAutoEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _autoEnabled
    }

    public var installedCLIPath: String? {
        lock.lock()
        defer { lock.unlock() }
        return cliPath
    }

    public var canAddScopedRoute: Bool {
        lock.lock()
        defer { lock.unlock() }
        return canSudoRoute
    }

    public func start() {
        queue.async { [weak self] in
            self?.bootstrapOnQueue()
        }
    }

    public func stop() {
        queue.sync {
            stopped = true
            debounceWork?.cancel()
            debounceWork = nil
            unplugWork?.cancel()
            unplugWork = nil
            teardownUSBWatcher()
            stopDriverOnQueue()
        }
    }

    public func setAutoEnabled(_ enabled: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self._autoEnabled = enabled
            self.lock.unlock()

            guard self.cliPath != nil else { return }
            if !self.hasRequiredSudo {
                self.emit(.needsPermission(sudoersLine: Self.sudoersLine(cliPath: self.cliPath!, username: NSUserName())))
                return
            }

            if enabled {
                self.userPausedSession = false
                self.armUSBWatcher()
                if !self.state.isConnected {
                    self.emit(.watching)
                    self.startSettleBurst(initialDelay: 0.2)
                }
            } else {
                self.debounceWork?.cancel()
                self.debounceWork = nil
                self.settleAttempt = 0
                self.teardownUSBWatcher()
                if !self.state.isConnected {
                    self.emit(.disabled)
                }
            }
        }
    }

    public func connectNow() {
        queue.async { [weak self] in
            guard let self else { return }
            self.userPausedSession = false
            self.debounceWork?.cancel()
            self.debounceWork = nil
            self.settleAttempt = 0
            self.refreshCapabilitiesOnQueue()
            guard let cli = self.cliPath else {
                self.emit(.unavailable(reason: "Install tetherkit-cli via Homebrew to enable Android RNDIS USB tethering. iPhone USB works natively without any driver."))
                return
            }
            guard self.hasRequiredSudo else {
                self.emit(.needsPermission(sudoersLine: Self.sudoersLine(cliPath: cli, username: NSUserName())))
                return
            }
            self.connectOnQueue(allowAutoRetry: false)
        }
    }

    public func disconnect() {
        queue.async { [weak self] in
            guard let self else { return }
            self.userPausedSession = true
            self.debounceWork?.cancel()
            self.debounceWork = nil
            self.settleAttempt = 0
            self.stopDriverOnQueue(forceIfExternal: true)
            self.onInterfaceRemoved?(Self.tetherInterface)
            if self.isAutoEnabled && self.hasRequiredSudo && self.cliPath != nil {
                self.emit(.watching)
            } else if self.cliPath != nil && self.hasRequiredSudo {
                self.emit(.disabled)
            }
        }
    }

    /// Re-checks once after Mac wakes from sleep, without running a polling timer.
    public func handleSystemWake() {
        queue.async { [weak self] in
            guard let self, !self.stopped, self.isAutoEnabled, !self.userPausedSession, self.hasRequiredSudo, self.cliPath != nil else { return }
            if let lease = self.readCurrentLease() {
                self.emit(.connected(interface: Self.tetherInterface, ip: lease.ip, router: lease.router, managedByNetwich: self.ownsDriver))
                ScopedRouteManager.shared.ensureScopedRoute(for: Self.tetherInterface, gateway: lease.router, allowPasswordlessSudo: self.canSudoRoute)
                self.onInterfaceReady?(Self.tetherInterface, lease.ip, lease.router)
                return
            }
            self.startSettleBurst(initialDelay: 1.2)
        }
    }

    // MARK: - Bootstrap & Capability Probe

    private func bootstrapOnQueue() {
        stopped = false
        userPausedSession = false
        refreshCapabilitiesOnQueue()

        guard let cli = cliPath else {
            emit(.unavailable(reason: "Install tetherkit-cli via Homebrew for automatic Android USB tethering. iPhone USB works natively."))
            return
        }

        // Adopt an already-active feth0 lease (e.g., started manually before launching Netwich).
        if let lease = readCurrentLease() {
            ownsDriver = false
            ScopedRouteManager.shared.ensureScopedRoute(
                for: Self.tetherInterface,
                gateway: lease.router,
                allowPasswordlessSudo: canSudoRoute
            )
            emit(.connected(interface: Self.tetherInterface, ip: lease.ip, router: lease.router, managedByNetwich: false))
            onInterfaceReady?(Self.tetherInterface, lease.ip, lease.router)
            if isAutoEnabled && hasRequiredSudo {
                armUSBWatcher()
            }
            return
        }

        guard hasRequiredSudo else {
            emit(.needsPermission(sudoersLine: Self.sudoersLine(cliPath: cli, username: NSUserName())))
            return
        }

        if isAutoEnabled {
            armUSBWatcher()
            emit(.watching)
            // Bounded startup settle burst so already-plugged phones connect automatically
            // without waiting for a replug or clicking Connect Now.
            startSettleBurst(initialDelay: 0.35)
        } else {
            emit(.disabled)
        }
    }

    private func refreshCapabilitiesOnQueue() {
        let found = Self.cliCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }
        lock.lock()
        cliPath = found
        lock.unlock()

        guard let cli = found else {
            hasRequiredSudo = false
            canSudoRoute = false
            driverArgs = []
            return
        }

        let help = ProcessRunner.run(cli, ["--help"], timeout: 4).output
        driverArgs = Self.parseDriverArgs(fromHelp: help)

        let okCLI = Self.checkSudoAllowed(cli)
        let okIPConfig = Self.checkSudoAllowed(Self.ipconfigPath)
        let okKillall = Self.checkSudoAllowed(Self.killallPath)
        let okRoute = Self.checkSudoAllowed(Self.routePath)

        lock.lock()
        hasRequiredSudo = okCLI && okIPConfig && okKillall
        canSudoRoute = okRoute
        lock.unlock()
    }

    private static func checkSudoAllowed(_ executablePath: String) -> Bool {
        ProcessRunner.run("/usr/bin/sudo", ["-n", "-l", executablePath], timeout: 3).succeeded
    }

    // MARK: - Zero-Polling IOKit USB Hotplug Watcher

    private func armUSBWatcher() {
        guard notificationPort == nil else { return }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, queue)
        notificationPort = port

        let context = Unmanaged.passUnretained(self).toOpaque()

        if let matchAdded = IOServiceMatching("IOUSBHostDevice") {
            let kr = IOServiceAddMatchingNotification(
                port,
                kIOMatchedNotification,
                matchAdded,
                { ctx, iterator in
                    guard let ctx else { return }
                    let manager = Unmanaged<AutoTetherManager>.fromOpaque(ctx).takeUnretainedValue()
                    let sawAny = AutoTetherManager.drain(iterator)
                    if sawAny {
                        manager.onUSBAdded()
                    }
                },
                context,
                &addedIterator
            )
            if kr == KERN_SUCCESS {
                _ = Self.drain(addedIterator)
            }
        }

        if let matchRNDIS = IOServiceMatching("IOUSBHostInterface") as NSMutableDictionary? {
            matchRNDIS["bInterfaceClass"] = 0xe0
            matchRNDIS["bInterfaceSubClass"] = 0x01
            matchRNDIS["bInterfaceProtocol"] = 0x03
            let kr = IOServiceAddMatchingNotification(
                port,
                kIOMatchedNotification,
                matchRNDIS,
                { ctx, iterator in
                    guard let ctx else { return }
                    let manager = Unmanaged<AutoTetherManager>.fromOpaque(ctx).takeUnretainedValue()
                    let sawAny = AutoTetherManager.drain(iterator)
                    if sawAny {
                        manager.onUSBAdded(isRNDISInterface: true)
                    }
                },
                context,
                &rndisAddedIterator
            )
            if kr == KERN_SUCCESS {
                _ = Self.drain(rndisAddedIterator)
            }
        }

        if let matchRemoved = IOServiceMatching("IOUSBHostDevice") {
            let kr = IOServiceAddMatchingNotification(
                port,
                kIOTerminatedNotification,
                matchRemoved,
                { ctx, iterator in
                    guard let ctx else { return }
                    let manager = Unmanaged<AutoTetherManager>.fromOpaque(ctx).takeUnretainedValue()
                    let sawAny = AutoTetherManager.drain(iterator)
                    if sawAny {
                        manager.onUSBRemoved()
                    }
                },
                context,
                &removedIterator
            )
            if kr == KERN_SUCCESS {
                _ = Self.drain(removedIterator)
            }
        }
    }

    private func teardownUSBWatcher() {
        if addedIterator != 0 {
            IOObjectRelease(addedIterator)
            addedIterator = 0
        }
        if rndisAddedIterator != 0 {
            IOObjectRelease(rndisAddedIterator)
            rndisAddedIterator = 0
        }
        if removedIterator != 0 {
            IOObjectRelease(removedIterator)
            removedIterator = 0
        }
        if let port = notificationPort {
            IONotificationPortDestroy(port)
            notificationPort = nil
        }
    }

    @discardableResult
    private static func drain(_ iterator: io_iterator_t) -> Bool {
        var count = 0
        while case let service = IOIteratorNext(iterator), service != 0 {
            IOObjectRelease(service)
            count += 1
        }
        return count > 0
    }

    private func onUSBAdded(isRNDISInterface: Bool = false) {
        guard !stopped, isAutoEnabled, hasRequiredSudo, cliPath != nil else { return }
        // A new USB attach or RNDIS toggle re-arms auto-connect even after a manual Disconnect.
        userPausedSession = false
        unplugWork?.cancel()
        unplugWork = nil
        if state.isConnected || state.isBusy { return }
        startSettleBurst(initialDelay: isRNDISInterface ? 0.5 : 1.0)
    }

    private func onUSBRemoved() {
        guard !stopped else { return }
        // Reset explicit pause when the cable leaves so the next plug-in auto-connects.
        if !state.isConnected {
            userPausedSession = false
            debounceWork?.cancel()
            debounceWork = nil
            settleAttempt = 0
            return
        }
        unplugWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.verifyAfterUnplugOnQueue()
        }
        unplugWork = work
        queue.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func startSettleBurst(initialDelay: TimeInterval) {
        debounceWork?.cancel()
        settleAttempt = 0
        scheduleProbe(delay: initialDelay)
    }

    private func scheduleNextRetryIfAvailable() {
        guard !stopped, isAutoEnabled, !userPausedSession, hasRequiredSudo, cliPath != nil else { return }
        guard settleAttempt < Self.settleDelays.count else {
            if !state.isConnected {
                emit(.watching)
            }
            return
        }
        let delay = Self.settleDelays[settleAttempt]
        settleAttempt += 1
        scheduleProbe(delay: delay)
    }

    private func scheduleProbe(delay: TimeInterval) {
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.probeAndConnectIfFound()
        }
        debounceWork = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func probeAndConnectIfFound() {
        guard !stopped, isAutoEnabled, !userPausedSession, hasRequiredSudo, let cli = cliPath else { return }
        if let lease = readCurrentLease() {
            settleAttempt = 0
            ScopedRouteManager.shared.ensureScopedRoute(
                for: Self.tetherInterface,
                gateway: lease.router,
                allowPasswordlessSudo: canSudoRoute
            )
            emit(.connected(interface: Self.tetherInterface, ip: lease.ip, router: lease.router, managedByNetwich: ownsDriver))
            onInterfaceReady?(Self.tetherInterface, lease.ip, lease.router)
            return
        }

        emit(.detecting)
        let list = ProcessRunner.run(cli, ["--list"], timeout: 5)
        guard Self.hasRNDISDevice(inListOutput: list.output) else {
            emit(.watching)
            scheduleNextRetryIfAvailable()
            return
        }

        connectOnQueue(allowAutoRetry: true)
    }

    private func verifyAfterUnplugOnQueue() {
        guard !stopped else { return }
        // If another USB device (not the phone) was unplugged, keep the tether alive.
        if Self.interfaceExists(Self.tetherInterface) && readCurrentLease() != nil {
            if let cli = cliPath {
                let list = ProcessRunner.run(cli, ["--list"], timeout: 4)
                if Self.hasRNDISDevice(inListOutput: list.output) {
                    return
                }
            } else {
                return
            }
        }
        debounceWork?.cancel()
        debounceWork = nil
        settleAttempt = 0
        userPausedSession = false
        stopDriverOnQueue(forceIfExternal: true)
        onInterfaceRemoved?(Self.tetherInterface)
        emit(isAutoEnabled && hasRequiredSudo ? .watching : .disabled)
    }

    // MARK: - Tether Lifecycle

    private func connectOnQueue(allowAutoRetry: Bool = false) {
        guard !stopped, let cli = cliPath else { return }

        if let lease = readCurrentLease() {
            settleAttempt = 0
            emit(.connected(interface: Self.tetherInterface, ip: lease.ip, router: lease.router, managedByNetwich: ownsDriver))
            ScopedRouteManager.shared.ensureScopedRoute(for: Self.tetherInterface, gateway: lease.router, allowPasswordlessSudo: canSudoRoute)
            onInterfaceReady?(Self.tetherInterface, lease.ip, lease.router)
            return
        }

        stopDriverOnQueue()

        // If a previous session left a stale feth0 (no lease) or lingering driver,
        // clean it up automatically instead of getting stuck asking for Disconnect.
        if Self.interfaceExists(Self.tetherInterface) || !Self.runningTetherKitPIDs().isEmpty {
            if allowAutoRetry && hasRequiredSudo {
                stopDriverOnQueue(forceIfExternal: true)
                Thread.sleep(forTimeInterval: 0.8)
            } else {
                emit(.error(message: "Another TetherKit session or \(Self.tetherInterface) already exists. Click Disconnect to reset."))
                return
            }
        }

        emit(.connecting(detail: "Starting TetherKit driver..."))

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        proc.arguments = ["-n", cli] + driverArgs
        // Discard stdio so a long-running background driver never buffers logs in RAM.
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            emit(.error(message: "Could not start TetherKit: \(error.localizedDescription)"))
            if allowAutoRetry { scheduleNextRetryIfAvailable() }
            return
        }

        driverProcess = proc
        driverPID = proc.processIdentifier
        ownsDriver = true

        // Wait up to 12s for `feth0` using a cheap in-process syscall (no subprocess spawn).
        var interfaceReady = false
        for _ in 0..<30 {
            if stopped || !proc.isRunning { break }
            if Self.interfaceExists(Self.tetherInterface) {
                interfaceReady = true
                break
            }
            Thread.sleep(forTimeInterval: 0.4)
        }

        guard interfaceReady else {
            stopDriverOnQueue()
            emit(.error(message: "Phone detected, but \(Self.tetherInterface) did not appear. Keep the phone unlocked with USB tethering on."))
            if allowAutoRetry { scheduleNextRetryIfAvailable() }
            return
        }

        emit(.connecting(detail: "Requesting DHCP lease..."))
        let dhcp = ProcessRunner.run("/usr/bin/sudo", ["-n", Self.ipconfigPath, "set", Self.tetherInterface, "DHCP"], timeout: 8)
        guard dhcp.succeeded else {
            stopDriverOnQueue()
            emit(.error(message: "DHCP setup failed for \(Self.tetherInterface)."))
            if allowAutoRetry { scheduleNextRetryIfAvailable() }
            return
        }

        for _ in 0..<40 {
            if stopped || !proc.isRunning { break }
            if let lease = readCurrentLease() {
                settleAttempt = 0
                ScopedRouteManager.shared.ensureScopedRoute(
                    for: Self.tetherInterface,
                    gateway: lease.router,
                    allowPasswordlessSudo: canSudoRoute
                )
                emit(.connected(interface: Self.tetherInterface, ip: lease.ip, router: lease.router, managedByNetwich: true))
                onInterfaceReady?(Self.tetherInterface, lease.ip, lease.router)
                return
            }
            Thread.sleep(forTimeInterval: 0.5)
        }

        stopDriverOnQueue()
        emit(.error(message: "No IP lease received on \(Self.tetherInterface). Re-check the cable and USB tethering toggle."))
        if allowAutoRetry { scheduleNextRetryIfAvailable() }
    }

    private func stopDriverOnQueue(forceIfExternal: Bool = false) {
        defer {
            driverProcess = nil
            driverPID = nil
            ownsDriver = false
        }

        if let proc = driverProcess, proc.isRunning {
            let pid = proc.processIdentifier
            proc.terminate()
            let deadline = Date().addingTimeInterval(2.5)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.15)
            }
            if proc.isRunning {
                let matching = Self.runningTetherKitPIDs()
                if matching.count == 1 && (matching[0] == pid || forceIfExternal) {
                    _ = ProcessRunner.run("/usr/bin/sudo", ["-n", Self.killallPath, "-TERM", "tetherkit-cli"], timeout: 4)
                    let secondDeadline = Date().addingTimeInterval(2.5)
                    while proc.isRunning && Date() < secondDeadline {
                        Thread.sleep(forTimeInterval: 0.15)
                    }
                }
            }
            return
        }

        if forceIfExternal && hasRequiredSudo {
            let matching = Self.runningTetherKitPIDs()
            if matching.count == 1 {
                _ = ProcessRunner.run("/usr/bin/sudo", ["-n", Self.killallPath, "-TERM", "tetherkit-cli"], timeout: 4)
                Thread.sleep(forTimeInterval: 0.6)
            }
        }
    }

    // MARK: - Helpers & Pure Parsers

    private func emit(_ next: AutoTetherState) {
        lock.lock()
        let changed = _state != next
        _state = next
        lock.unlock()
        if changed {
            onStateChange?(next)
        }
    }

    private func readCurrentLease() -> (ip: String, router: String)? {
        guard Self.interfaceExists(Self.tetherInterface) else { return nil }
        let ipOut = ProcessRunner.run(Self.ipconfigPath, ["getifaddr", Self.tetherInterface], timeout: 3).output
        let routerOut = ProcessRunner.run(Self.ipconfigPath, ["getoption", Self.tetherInterface, "router"], timeout: 3).output
        return Self.parseIPConfig(ipOutput: ipOut, routerOutput: routerOut)
    }

    private static func interfaceExists(_ name: String) -> Bool {
        name.withCString { if_nametoindex($0) != 0 }
    }

    private static func runningTetherKitPIDs() -> [Int32] {
        let out = ProcessRunner.run("/usr/bin/pgrep", ["-x", "tetherkit-cli"], timeout: 3)
        guard out.succeeded else { return [] }
        return out.output
            .split(whereSeparator: \.isNewline)
            .compactMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// Parses `tetherkit-cli --help` output for optional low-overhead flags.
    public static func parseDriverArgs(fromHelp helpText: String) -> [String] {
        var args: [String] = []
        if helpText.range(of: "--stats.*(0.*disabl|disabl.*0)", options: [.regularExpression, .caseInsensitive]) != nil {
            args += ["--stats", "0"]
        }
        if helpText.contains("--log") && helpText.contains("warn") {
            args += ["--log", "warn"]
        }
        return args
    }

    /// Returns true if `tetherkit-cli --list` output indicates at least one attached RNDIS device.
    public static func hasRNDISDevice(inListOutput output: String) -> Bool {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        if lower.contains("no rndis device found")
            || lower.range(of: #"(?<![0-9])0\s+devices?(?![0-9])"#, options: .regularExpression) != nil {
            return false
        }
        // Prefer an explicit USB VID:PID entry (e.g. "Bus 000 Device 001: 04e8:6864 ...").
        if lower.range(of: #"bus\s+\d+\s+device\s+\d+:\s*[0-9a-f]{4}:[0-9a-f]{4}"#, options: .regularExpression) != nil {
            return true
        }
        let meaningfulLines = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                guard !line.isEmpty else { return false }
                let l = line.lowercased()
                if l.contains("libusb initialized") || l.hasPrefix("info ") || l.hasPrefix("debug ") || l.hasPrefix("warn ") {
                    return false
                }
                if l.hasPrefix("check that:") || l.hasPrefix("usb tethering") || l.hasPrefix("and trusts") {
                    return false
                }
                return true
            }
        return !meaningfulLines.isEmpty
    }

    /// Extracts valid IPv4 address + gateway from `ipconfig` output.
    public static func parseIPConfig(ipOutput: String, routerOutput: String) -> (ip: String, router: String)? {
        let ip = ipOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        let router = routerOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isIPv4(ip), isIPv4(router) else { return nil }
        return (ip, router)
    }

    private static func isIPv4(_ value: String) -> Bool {
        var sin = sockaddr_in()
        return value.withCString { inet_pton(AF_INET, $0, &sin.sin_addr) } == 1
    }

    /// One-time sudoers rule allowing zero-prompt background Android USB tethering.
    public static func sudoersLine(cliPath: String, username: String) -> String {
        "\(username) ALL=(ALL) NOPASSWD: \(cliPath), \(ipconfigPath), \(routePath), \(killallPath), /sbin/ifconfig"
    }
}
