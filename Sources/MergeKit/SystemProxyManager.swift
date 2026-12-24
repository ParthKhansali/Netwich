import Foundation

/// Manages the macOS system SOCKS (and optional HTTP/HTTPS) proxy plus LAN bypass domains
/// across network services.
///
/// Rules:
/// 1. Snapshot every service's previous proxy + bypass config *before* mutating.
/// 2. Batch elevation into a single native macOS password sheet when admin rights are needed.
/// 3. Never block app launch: zero subprocess work in `init`.
public final class SystemProxyManager: @unchecked Sendable {
    public struct ServiceProxyStatus: Sendable, Identifiable, Equatable {
        public var id: String { name }
        public let name: String
        public var isEnabled: Bool
        public var server: String
        public var port: Int

        public init(name: String, isEnabled: Bool, server: String, port: Int) {
            self.name = name
            self.isEnabled = isEnabled
            self.server = server
            self.port = port
        }
    }

    public enum SetupError: LocalizedError {
        case noServices
        case permissionDenied
        case restoreFailed(String)
        case commandFailed(String)

        public var errorDescription: String? {
            switch self {
            case .noServices:
                return "No active network service was found. Connect to Wi-Fi or plug in your phone, then try again."
            case .permissionDenied:
                return "macOS did not grant administrator access, so the system proxy was left unchanged."
            case .restoreFailed(let detail):
                return "Netwich could not restore your original proxy settings: \(detail)"
            case .commandFailed(let detail):
                return "macOS rejected the proxy change: \(detail)"
            }
        }
    }

    private struct ServiceSnapshot: Codable, Sendable {
        var server: String
        var port: Int
        var isEnabled: Bool
        var httpServer: String?
        var httpPort: Int?
        var httpEnabled: Bool?
        var httpsServer: String?
        var httpsPort: Int?
        var httpsEnabled: Bool?
        var bypassDomains: [String]?
    }

    private struct SavedState: Codable, Sendable {
        var version: Int = 3
        var host: String
        var port: UInt16
        var services: [String: ServiceSnapshot]
        var updated: Date
    }

    private static let vpnMarkers = ["vpn", "wireguard", "tailscale", "proton", "zerotier", "openvpn", "ipsec"]

    private let workQueue = DispatchQueue(label: "dev.parth.netwich.systemproxy", qos: .userInitiated)
    private let stateFileURL: URL
    private let lock = NSLock()
    private var appliedServices: Set<String> = []

    public init(stateFileURL: URL? = nil) {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let directory = (appSupport ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("Netwich", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.stateFileURL = stateFileURL ?? directory.appendingPathComponent("proxy_state.json")
    }

    // MARK: - Inspection

    public func listServices() -> [String] {
        Self.parseServices(ProcessRunner.run(ProcessRunner.networksetup, ["-listallnetworkservices"]).output)
    }

    static func parseServices(_ output: String) -> [String] {
        output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                !line.isEmpty
                    && !line.hasPrefix("An asterisk")
                    && !line.hasPrefix("*")
            }
    }

    func configurableServices() -> [String] {
        listServices().filter { service in
            let lower = service.lowercased()
            return !Self.vpnMarkers.contains { lower.contains($0) }
        }
    }

    public func getStatus(for service: String) -> ServiceProxyStatus {
        Self.status(from: ProcessRunner.run(ProcessRunner.networksetup, ["-getsocksfirewallproxy", service]).output, service: service)
    }

    private func getBypassDomains(for service: String) -> [String] {
        let output = ProcessRunner.run(ProcessRunner.networksetup, ["-getproxybypassdomains", service]).output
        if output.lowercased().contains("there aren't any bypass domains") {
            return []
        }
        return output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func status(from output: String, service: String) -> ServiceProxyStatus {
        var isEnabled = false
        var server = ""
        var port = 0

        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("enabled:") {
                isEnabled = trimmed.lowercased().contains("yes")
            } else if trimmed.lowercased().hasPrefix("server:") {
                server = trimmed.dropFirst("Server:".count).trimmingCharacters(in: .whitespaces)
            } else if trimmed.lowercased().hasPrefix("port:") {
                port = Int(trimmed.dropFirst("Port:".count).trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        return ServiceProxyStatus(name: service, isEnabled: isEnabled, server: server, port: port)
    }

    public var isProxyActive: Bool {
        configurableServices().contains { service in
            let status = getStatus(for: service)
            return status.isEnabled && Self.isLoopback(status.server)
        }
    }

    static func isLoopback(_ server: String) -> Bool {
        let host = server.lowercased()
        return host == "127.0.0.1" || host == "localhost" || host == "::1"
    }

    // MARK: - Enable / Restore

    public func enableProxy(
        host: String = "127.0.0.1",
        port: UInt16 = 1080,
        alsoSetHTTPProxy: Bool = false,
        bypassDomains: [String] = RoutingPolicy.defaultBypassDomains
    ) throws {
        try workQueue.sync {
            let services = configurableServices()
            guard !services.isEmpty else { throw SetupError.noServices }

            var snapshots: [String: ServiceSnapshot] = [:]
            for service in services {
                let socks = getStatus(for: service)
                let http = Self.status(from: ProcessRunner.run(ProcessRunner.networksetup, ["-getwebproxy", service]).output, service: service)
                let https = Self.status(from: ProcessRunner.run(ProcessRunner.networksetup, ["-getsecurewebproxy", service]).output, service: service)
                let bypass = getBypassDomains(for: service)

                snapshots[service] = ServiceSnapshot(
                    server: socks.server,
                    port: socks.port,
                    isEnabled: socks.isEnabled,
                    httpServer: http.server,
                    httpPort: http.port,
                    httpEnabled: http.isEnabled,
                    httpsServer: https.server,
                    httpsPort: https.port,
                    httpsEnabled: https.isEnabled,
                    bypassDomains: bypass
                )
            }

            // Persist *before* mutating so any crash can restore cleanly.
            saveState(SavedState(host: host, port: port, services: snapshots, updated: Date()))

            var commands: [[String]] = []
            for service in services {
                commands.append([ProcessRunner.networksetup, "-setsocksfirewallproxy", service, host, String(port)])
                commands.append([ProcessRunner.networksetup, "-setsocksfirewallproxystate", service, "on"])
                if alsoSetHTTPProxy {
                    commands.append([ProcessRunner.networksetup, "-setwebproxy", service, host, String(port)])
                    commands.append([ProcessRunner.networksetup, "-setwebproxystate", service, "on"])
                    commands.append([ProcessRunner.networksetup, "-setsecurewebproxy", service, host, String(port)])
                    commands.append([ProcessRunner.networksetup, "-setsecurewebproxystate", service, "on"])
                }
                if !bypassDomains.isEmpty {
                    let existing = snapshots[service]?.bypassDomains ?? []
                    var merged = existing
                    for item in bypassDomains where !merged.contains(item) {
                        merged.append(item)
                    }
                    commands.append([ProcessRunner.networksetup, "-setproxybypassdomains", service] + merged)
                }
            }

            try runPossiblyElevated(commands, allowElevation: true)

            let applied = services.filter { service in
                let status = getStatus(for: service)
                return status.isEnabled && Self.isLoopback(status.server)
            }
            guard !applied.isEmpty else {
                throw SetupError.commandFailed("the proxy did not stick for any network service")
            }

            lock.lock()
            appliedServices = Set(applied)
            lock.unlock()
        }
    }

    @discardableResult
    public func disableProxy() -> Bool {
        workQueue.sync {
            restoreLocked(allowElevation: true)
        }
    }

    public func disableProxyAsync(completion: (@Sendable (Bool) -> Void)? = nil) {
        workQueue.async { [weak self] in
            guard let self else { return }
            let ok = self.restoreLocked(allowElevation: true)
            completion?(ok)
        }
    }

    @discardableResult
    private func restoreLocked(allowElevation: Bool) -> Bool {
        guard let state = loadState() else {
            let leftovers = configurableServices().filter { service in
                let status = getStatus(for: service)
                return status.isEnabled && Self.isLoopback(status.server) && status.port == 1080
            }
            guard !leftovers.isEmpty else { return true }
            let commands = leftovers.map { [ProcessRunner.networksetup, "-setsocksfirewallproxystate", $0, "off"] }
            _ = try? runPossiblyElevated(commands, allowElevation: allowElevation)
            return true
        }

        var commands: [[String]] = []
        for (service, snapshot) in state.services {
            if snapshot.isEnabled, !snapshot.server.isEmpty, snapshot.port > 0 {
                commands.append([ProcessRunner.networksetup, "-setsocksfirewallproxy", service, snapshot.server, String(snapshot.port)])
                commands.append([ProcessRunner.networksetup, "-setsocksfirewallproxystate", service, "on"])
            } else {
                commands.append([ProcessRunner.networksetup, "-setsocksfirewallproxystate", service, "off"])
            }

            if let httpEnabled = snapshot.httpEnabled {
                if httpEnabled, let s = snapshot.httpServer, !s.isEmpty, let p = snapshot.httpPort, p > 0 {
                    commands.append([ProcessRunner.networksetup, "-setwebproxy", service, s, String(p)])
                    commands.append([ProcessRunner.networksetup, "-setwebproxystate", service, "on"])
                } else {
                    commands.append([ProcessRunner.networksetup, "-setwebproxystate", service, "off"])
                }
            }

            if let httpsEnabled = snapshot.httpsEnabled {
                if httpsEnabled, let s = snapshot.httpsServer, !s.isEmpty, let p = snapshot.httpsPort, p > 0 {
                    commands.append([ProcessRunner.networksetup, "-setsecurewebproxy", service, s, String(p)])
                    commands.append([ProcessRunner.networksetup, "-setsecurewebproxystate", service, "on"])
                } else {
                    commands.append([ProcessRunner.networksetup, "-setsecurewebproxystate", service, "off"])
                }
            }

            if let bypass = snapshot.bypassDomains {
                if bypass.isEmpty {
                    commands.append([ProcessRunner.networksetup, "-setproxybypassdomains", service, "Empty"])
                } else {
                    commands.append([ProcessRunner.networksetup, "-setproxybypassdomains", service] + bypass)
                }
            }
        }

        do {
            try runPossiblyElevated(commands, allowElevation: allowElevation)
        } catch {
            return false
        }

        try? FileManager.default.removeItem(at: stateFileURL)
        lock.lock()
        appliedServices.removeAll()
        lock.unlock()
        return true
    }

    public func recoverStaleState() {
        workQueue.async { [weak self] in
            guard let self else { return }
            guard self.loadState() != nil else { return }
            _ = self.restoreLocked(allowElevation: false)
        }
    }

    public static func emergencyDisableAll(port: UInt16 = 1080) {
        let manager = SystemProxyManager()
        let targets = manager.configurableServices().filter { service in
            let status = manager.getStatus(for: service)
            return status.isEnabled && isLoopback(status.server) && status.port == Int(port)
        }
        guard !targets.isEmpty else { return }
        for service in targets {
            _ = ProcessRunner.run(ProcessRunner.networksetup, ["-setsocksfirewallproxystate", service, "off"], timeout: 8)
        }
    }

    // MARK: - Elevation

    private func runPossiblyElevated(_ commands: [[String]], allowElevation: Bool) throws {
        guard !commands.isEmpty else { return }

        var needsRights: [[String]] = []
        for command in commands {
            let result = ProcessRunner.run(command[0], Array(command.dropFirst()), timeout: 30)
            if result.succeeded { continue }
            if ProcessRunner.isPermissionFailure(result) {
                needsRights.append(command)
            } else {
                throw SetupError.commandFailed(result.output.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }

        guard !needsRights.isEmpty else { return }
        guard allowElevation else { throw SetupError.permissionDenied }

        do {
            _ = try PrivilegedShell.run(needsRights, timeout: 120)
        } catch PrivilegedShell.ElevationError.cancelled {
            throw SetupError.permissionDenied
        } catch {
            throw SetupError.commandFailed(error.localizedDescription)
        }
    }

    // MARK: - Persistence

    private func saveState(_ state: SavedState) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: stateFileURL, options: .atomic)
    }

    private func loadState() -> SavedState? {
        guard let data = try? Data(contentsOf: stateFileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SavedState.self, from: data)
    }
}
