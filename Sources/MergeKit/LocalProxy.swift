import Darwin
import Foundation
import Network

public enum LocalProxyError: Error, LocalizedError {
    case posix(Int32, String)
    case unsupportedVersion
    case unsupportedCommand
    case connectionFailed(String)
    case hostResolutionFailed
    case interfaceBindFailed(String, Int32)

    public var errorDescription: String? {
        switch self {
        case .posix(let code, let msg): return "\(msg) (errno \(code))"
        case .unsupportedVersion: return "Only SOCKS5 and HTTP proxy requests are supported"
        case .unsupportedCommand: return "Command not supported"
        case .connectionFailed(let host): return "Connection to \(host) failed"
        case .hostResolutionFailed: return "Failed to resolve host"
        case .interfaceBindFailed(let name, let code):
            return "Could not bind traffic to \(name) (errno \(code))"
        }
    }
}

/// Snapshot of an active proxied flow for the Live Traffic Inspector UI.
public struct ActiveFlowInfo: Sendable, Identifiable, Equatable {
    public var id: UInt64
    public var host: String
    public var port: UInt16
    public var link: String
    public var proto: String
    public var rxBytes: UInt64
    public var txBytes: UInt64
    public var matchedRule: String?
    public var startedAt: Date

    public init(
        id: UInt64,
        host: String,
        port: UInt16,
        link: String,
        proto: String,
        rxBytes: UInt64,
        txBytes: UInt64,
        matchedRule: String?,
        startedAt: Date
    ) {
        self.id = id
        self.host = host
        self.port = port
        self.link = link
        self.proto = proto
        self.rxBytes = rxBytes
        self.txBytes = txBytes
        self.matchedRule = matchedRule
        self.startedAt = startedAt
    }
}

/// Multi-protocol local proxy server (SOCKS5 + HTTP CONNECT + plain HTTP) that
/// distributes outbound TCP flows across multiple physical network interfaces.
///
/// Runs unprivileged in userspace on 127.0.0.1:1080 with zero root, zero kernel
/// extensions, and zero paid Apple Developer entitlements.
public final class LocalProxyServer: @unchecked Sendable {
    public struct Config: Sendable {
        public var port: UInt16 = 1080
        public var host: String = "127.0.0.1"
        public var bufferSize: Int = 65_536
        public var connectionTimeoutSeconds: Int = 10
        public var maxConnections: Int = 512

        public init(port: UInt16 = 1080, host: String = "127.0.0.1") {
            self.port = port
            self.host = host
        }
    }

    public struct Metrics: Sendable {
        public var totalConnections: UInt64 = 0
        public var activeConnections: Int = 0
        public var totalBytesIn: UInt64 = 0
        public var totalBytesOut: UInt64 = 0
        public var blockedCount: UInt64 = 0
        public var lastError: String?

        public init() {}
    }

    private let config: Config
    private let scheduler: Scheduler
    public let routingPolicy: RoutingPolicy
    public let dnsResolver: DNSResolver
    public let usageTracker: DataUsageTracker?

    private var serverSocket: Int32 = -1
    private var isRunning = false
    private let stateLock = NSLock()
    private var acceptThread: Thread?

    private var nextFlowID: UInt64 = 1
    private var activeCount: Int = 0
    private var totalCount: UInt64 = 0
    private var blockedTotal: UInt64 = 0
    private var bytesRx: UInt64 = 0
    private var bytesTx: UInt64 = 0
    private var lastErr: String?

    private var bytesRxByLink: [String: UInt64] = [:]
    private var bytesTxByLink: [String: UInt64] = [:]
    private var activeFlowsByLink: [String: Int] = [:]
    private var activeFlowTable: [UInt64: ActiveFlowInfo] = [:]
    private var liveSockets: Set<Int32> = []

    public init(
        config: Config = Config(),
        scheduler: Scheduler,
        routingPolicy: RoutingPolicy = RoutingPolicy(),
        dnsResolver: DNSResolver = DNSResolver(),
        usageTracker: DataUsageTracker? = nil
    ) {
        self.config = config
        self.scheduler = scheduler
        self.routingPolicy = routingPolicy
        self.dnsResolver = dnsResolver
        self.usageTracker = usageTracker
    }

    public var port: UInt16 { config.port }

    public var isServerRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return isRunning
    }

    public var metrics: Metrics {
        stateLock.lock()
        defer { stateLock.unlock() }
        var m = Metrics()
        m.totalConnections = totalCount
        m.activeConnections = activeCount
        m.totalBytesIn = bytesRx
        m.totalBytesOut = bytesTx
        m.blockedCount = blockedTotal
        m.lastError = lastErr
        return m
    }

    public func activeFlows(limit: Int = 64) -> [ActiveFlowInfo] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return activeFlowTable.values
            .sorted { $0.startedAt > $1.startedAt }
            .prefix(limit)
            .map { $0 }
    }

    public func linkThroughput() -> [String: (rx: UInt64, tx: UInt64, flows: Int)] {
        stateLock.lock()
        defer { stateLock.unlock() }
        var result: [String: (rx: UInt64, tx: UInt64, flows: Int)] = [:]
        let keys = Set(bytesRxByLink.keys).union(activeFlowsByLink.keys).union(bytesTxByLink.keys)
        for key in keys {
            result[key] = (
                rx: bytesRxByLink[key] ?? 0,
                tx: bytesTxByLink[key] ?? 0,
                flows: activeFlowsByLink[key] ?? 0
            )
        }
        return result
    }

    public func start() throws {
        stateLock.lock()
        guard !isRunning else {
            stateLock.unlock()
            return
        }

        let sock = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard sock >= 0 else {
            let err = errno
            stateLock.unlock()
            throw LocalProxyError.posix(err, "socket creation failed")
        }

        var opt: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &opt, socklen_t(MemoryLayout<Int32>.size))
        #if canImport(Darwin)
        setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &opt, socklen_t(MemoryLayout<Int32>.size))
        #endif

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = config.port.bigEndian

        var parsed = in_addr()
        guard inet_pton(AF_INET, config.host, &parsed) == 1 else {
            close(sock)
            stateLock.unlock()
            throw LocalProxyError.posix(EINVAL, "invalid bind address \(config.host)")
        }
        addr.sin_addr = parsed

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        guard bindRes == 0 else {
            let err = errno
            close(sock)
            stateLock.unlock()
            throw LocalProxyError.posix(err, "bind to \(config.host):\(config.port) failed")
        }

        guard listen(sock, 1_024) == 0 else {
            let err = errno
            close(sock)
            stateLock.unlock()
            throw LocalProxyError.posix(err, "listen failed")
        }

        serverSocket = sock
        isRunning = true
        stateLock.unlock()

        let thread = Thread { [weak self] in
            self?.acceptLoop()
        }
        thread.name = "dev.parth.netwich.proxy.accept"
        thread.qualityOfService = .userInitiated
        thread.start()
        acceptThread = thread
    }

    public func stop() {
        stateLock.lock()
        guard isRunning else {
            stateLock.unlock()
            return
        }
        isRunning = false
        let sock = serverSocket
        serverSocket = -1
        let sockets = liveSockets
        liveSockets.removeAll()
        stateLock.unlock()

        if sock >= 0 {
            shutdown(sock, SHUT_RDWR)
            close(sock)
        }
        for fd in sockets {
            shutdown(fd, SHUT_RDWR)
        }
        usageTracker?.flush()
    }

    // MARK: - Accept Loop

    private func acceptLoop() {
        while true {
            stateLock.lock()
            let sock = serverSocket
            let running = isRunning
            stateLock.unlock()

            guard running, sock >= 0 else { break }

            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)

            let clientSock = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(sock, $0, &clientLen)
                }
            }

            guard clientSock >= 0 else {
                if !isServerRunning { break }
                if errno == EINTR { continue }
                Thread.sleep(forTimeInterval: 0.03)
                continue
            }

            #if canImport(Darwin)
            var opt: Int32 = 1
            setsockopt(clientSock, SOL_SOCKET, SO_NOSIGPIPE, &opt, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(clientSock, IPPROTO_TCP, TCP_NODELAY, &opt, socklen_t(MemoryLayout<Int32>.size))
            #endif

            stateLock.lock()
            if activeCount >= config.maxConnections {
                stateLock.unlock()
                close(clientSock)
                continue
            }
            let flowID = nextFlowID
            nextFlowID &+= 1
            activeCount += 1
            totalCount += 1
            liveSockets.insert(clientSock)
            stateLock.unlock()

            // Dedicated lightweight pthread avoids starving GCD's 64-thread worker pool
            // when dozens of long-lived HTTP/WebSocket/SSH tunnels stay open concurrently.
            let worker = Thread { [weak self] in
                self?.handleClient(clientSock: clientSock, flowID: flowID)
            }
            worker.stackSize = 256 * 1024
            worker.qualityOfService = .userInitiated
            worker.start()
        }
    }

    // MARK: - Protocol Auto-Detection (SOCKS5 vs HTTP/HTTPS Proxy)

    private func handleClient(clientSock: Int32, flowID: UInt64) {
        defer {
            close(clientSock)
            stateLock.lock()
            activeCount = max(0, activeCount - 1)
            liveSockets.remove(clientSock)
            activeFlowTable.removeValue(forKey: flowID)
            stateLock.unlock()
        }

        // Wait up to 15s for the client's first byte so idle preconnects don't leak workers.
        var peekByte: UInt8 = 0
        var pfd = pollfd(fd: clientSock, events: Int16(POLLIN), revents: 0)
        guard poll(&pfd, 1, 15_000) > 0 else { return }
        let peeked = recv(clientSock, &peekByte, 1, MSG_PEEK)
        guard peeked == 1 else { return }

        if peekByte == 0x05 {
            handleSOCKS5(clientSock: clientSock, flowID: flowID)
        } else {
            handleHTTPProxy(clientSock: clientSock, flowID: flowID)
        }
    }

    // MARK: - SOCKS5 Handler

    private func handleSOCKS5(clientSock: Int32, flowID: UInt64) {
        do {
            let verMethod = try readExact(socket: clientSock, count: 2)
            guard verMethod[0] == 0x05 else { return }
            let nMethods = Int(verMethod[1])
            guard nMethods > 0 else { return }
            let methods = try readExact(socket: clientSock, count: nMethods)

            var requestedInterface: String?

            if methods.contains(0x02) {
                try writeExact(socket: clientSock, data: [0x05, 0x02])
                let authHeader = try readExact(socket: clientSock, count: 2)
                guard authHeader[0] == 0x01 else {
                    _ = try? writeExact(socket: clientSock, data: [0x01, 0x01])
                    return
                }
                let ulen = Int(authHeader[1])
                if ulen > 0 {
                    let uBytes = try readExact(socket: clientSock, count: ulen)
                    if let user = String(bytes: uBytes, encoding: .utf8), !user.isEmpty {
                        requestedInterface = user
                    }
                }
                let plen = Int(try readExact(socket: clientSock, count: 1)[0])
                if plen > 0 {
                    _ = try readExact(socket: clientSock, count: plen)
                }
                try writeExact(socket: clientSock, data: [0x01, 0x00])
            } else if methods.contains(0x00) {
                try writeExact(socket: clientSock, data: [0x05, 0x00])
            } else {
                _ = try? writeExact(socket: clientSock, data: [0x05, 0xFF])
                return
            }

            let reqHeader = try readExact(socket: clientSock, count: 4)
            guard reqHeader[0] == 0x05 else { return }
            let cmd = reqHeader[1]
            let atyp = reqHeader[3]

            guard cmd == 0x01 else {
                _ = try? writeExact(socket: clientSock, data: [0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
                return
            }

            let targetHost: String
            let targetFamily: AddressFamily

            switch atyp {
            case 0x01:
                let ipBytes = try readExact(socket: clientSock, count: 4)
                targetHost = "\(ipBytes[0]).\(ipBytes[1]).\(ipBytes[2]).\(ipBytes[3])"
                targetFamily = .v4
            case 0x03:
                let domainLen = Int(try readExact(socket: clientSock, count: 1)[0])
                guard domainLen > 0 else { return }
                let domainBytes = try readExact(socket: clientSock, count: domainLen)
                guard let domainStr = String(bytes: domainBytes, encoding: .utf8) else { return }
                targetHost = domainStr
                targetFamily = AddressFamily.infer(host: domainStr)
            case 0x04:
                let ip6Bytes = try readExact(socket: clientSock, count: 16)
                var addr6 = in6_addr()
                withUnsafeMutableBytes(of: &addr6) { $0.copyBytes(from: ip6Bytes) }
                var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                inet_ntop(AF_INET6, &addr6, &buffer, socklen_t(INET6_ADDRSTRLEN))
                targetHost = String(cString: buffer)
                targetFamily = .v6
            default:
                _ = try? writeExact(socket: clientSock, data: [0x05, 0x08, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
                return
            }

            let portBytes = try readExact(socket: clientSock, count: 2)
            let targetPort = UInt16(portBytes[0]) << 8 | UInt16(portBytes[1])

            try connectAndRelay(
                clientSock: clientSock,
                flowID: flowID,
                host: targetHost,
                port: targetPort,
                family: targetFamily,
                proto: "SOCKS5",
                requestedInterface: requestedInterface,
                initialPayload: nil,
                onConnected: {
                    try writeExact(socket: clientSock, data: [0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
                },
                onRefused: { code in
                    _ = try? writeExact(socket: clientSock, data: [0x05, code, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
                }
            )
        } catch {
            recordLastError(error.localizedDescription)
        }
    }

    // MARK: - HTTP CONNECT & Plain HTTP Proxy Handler

    private func handleHTTPProxy(clientSock: Int32, flowID: UInt64) {
        var headerBuf = Data()
        let maxHeader = 16 * 1024
        let delimiter = Data("\r\n\r\n".utf8)
        var temp = [UInt8](repeating: 0, count: 4096)

        while headerBuf.count < maxHeader {
            let n = recv(clientSock, &temp, temp.count, 0)
            guard n > 0 else { return }
            headerBuf.append(contentsOf: temp[0..<n])
            if headerBuf.range(of: delimiter) != nil { break }
        }

        guard let headerRange = headerBuf.range(of: delimiter),
              let headerText = String(data: headerBuf[..<headerRange.lowerBound], encoding: .utf8) else {
            return
        }
        let leftover = Data(headerBuf[headerRange.upperBound...])
        let lines = headerText.components(separatedBy: "\r\n")
        guard let firstLine = lines.first else { return }
        let parts = firstLine.split(separator: " ").map(String.init)
        guard parts.count >= 2 else { return }

        let method = parts[0].uppercased()
        let rawTarget = parts[1]

        do {
            if method == "CONNECT" {
                guard let (host, port) = Self.parseHostPort(rawTarget, defaultPort: 443) else {
                    _ = try? writeExact(socket: clientSock, data: Array("HTTP/1.1 400 Bad Request\r\n\r\n".utf8))
                    return
                }
                try connectAndRelay(
                    clientSock: clientSock,
                    flowID: flowID,
                    host: host,
                    port: port,
                    family: AddressFamily.infer(host: host),
                    proto: "HTTPS",
                    requestedInterface: nil,
                    initialPayload: leftover.isEmpty ? nil : leftover,
                    onConnected: {
                        try writeExact(socket: clientSock, data: Array("HTTP/1.1 200 Connection Established\r\n\r\n".utf8))
                    },
                    onRefused: { code in
                        let status = code == 0x02 ? "403 Forbidden" : "502 Bad Gateway"
                        _ = try? writeExact(socket: clientSock, data: Array("HTTP/1.1 \(status)\r\n\r\n".utf8))
                    }
                )
            } else if let url = URL(string: rawTarget), let host = url.host, url.scheme?.lowercased() == "http" {
                let port = UInt16(url.port ?? 80)
                let path = url.path.isEmpty ? "/" : url.path
                let query = url.query.map { "?\($0)" } ?? ""
                let version = parts.count >= 3 ? parts[2] : "HTTP/1.1"
                var rebuilt = "\(method) \(path)\(query) \(version)\r\n"
                for line in lines.dropFirst() {
                    if line.lowercased().hasPrefix("proxy-connection:") { continue }
                    rebuilt += "\(line)\r\n"
                }
                rebuilt += "\r\n"
                var payload = Data(rebuilt.utf8)
                if !leftover.isEmpty { payload.append(leftover) }

                try connectAndRelay(
                    clientSock: clientSock,
                    flowID: flowID,
                    host: host,
                    port: port,
                    family: AddressFamily.infer(host: host),
                    proto: "HTTP",
                    requestedInterface: nil,
                    initialPayload: payload,
                    onConnected: {},
                    onRefused: { code in
                        let status = code == 0x02 ? "403 Forbidden" : "502 Bad Gateway"
                        _ = try? writeExact(socket: clientSock, data: Array("HTTP/1.1 \(status)\r\n\r\n".utf8))
                    }
                )
            } else {
                _ = try? writeExact(socket: clientSock, data: Array("HTTP/1.1 405 Method Not Allowed\r\n\r\n".utf8))
            }
        } catch {
            recordLastError(error.localizedDescription)
        }
    }

    // MARK: - Unified Routing, Connect & Relay

    private func connectAndRelay(
        clientSock: Int32,
        flowID: UInt64,
        host: String,
        port: UInt16,
        family: AddressFamily,
        proto: String,
        requestedInterface: String?,
        initialPayload: Data?,
        onConnected: () throws -> Void,
        onRefused: (UInt8) -> Void
    ) throws {
        let startTime = Date()
        let (decision, matchedRule) = routingPolicy.evaluate(host: host)

        if case .block = decision, requestedInterface == nil {
            stateLock.lock()
            blockedTotal &+= 1
            stateLock.unlock()
            onRefused(0x02) // SOCKS5 ruleset block / HTTP 403
            return
        }

        var outboundSock: Int32 = -1
        var activeLinkID: LinkID?
        var acquiredFromScheduler = false
        var attemptedLinks = Set<LinkID>()

        let resolvedIPs = dnsResolver.resolve(host: host, preferV6: family == .v6)
        guard !resolvedIPs.isEmpty else {
            onRefused(0x04)
            throw LocalProxyError.hostResolutionFailed
        }

        func tryConnectLink(_ link: LinkID, acquired: Bool) -> Bool {
            attemptedLinks.insert(link)
            let connectStart = CFAbsoluteTimeGetCurrent()
            do {
                let fd = try connectBound(
                    ips: resolvedIPs,
                    port: port,
                    interfaceName: link.name,
                    family: family
                )
                let rttMs = (CFAbsoluteTimeGetCurrent() - connectStart) * 1000.0
                scheduler.probeResult(link, ok: true, rttMs: rttMs)
                outboundSock = fd
                activeLinkID = link
                acquiredFromScheduler = acquired
                return true
            } catch {
                if acquired {
                    scheduler.release(link, family: family, succeeded: false, error: error.localizedDescription)
                }
                return false
            }
        }

        // 1. Explicit interface request (e.g. parallel chunk download worker)
        if let iface = requestedInterface, !iface.isEmpty {
            let linkID = LinkID(iface)
            if let acquired = scheduler.acquireSpecific(linkID, family: family) {
                _ = tryConnectLink(acquired, acquired: true)
            } else {
                // Interface not managed by scheduler (or temporarily capped): still honour
                // explicit chunk pinning without corrupting scheduler busy counters.
                _ = tryConnectLink(linkID, acquired: false)
            }
        } else {
            // 2. Policy-driven selection
            switch decision {
            case .direct:
                break // go straight to unbound fallback below
            case .block:
                onRefused(0x02)
                return
            case .pin(let pinnedID):
                if let acquired = scheduler.acquireSpecific(pinnedID, family: family) {
                    _ = tryConnectLink(acquired, acquired: true)
                }
            case .primary:
                if let primary = scheduler.acquirePrimary(family, avoiding: attemptedLinks) {
                    _ = tryConnectLink(primary, acquired: true)
                }
            case .stack:
                break
            }

            // 3. Weighted least-flows across remaining healthy links (skip when direct)
            if outboundSock < 0 && decision != .direct {
                let mode = routingPolicy.mode
                for _ in 0..<3 {
                    if let candidate = scheduler.acquire(family, avoiding: attemptedLinks, mode: mode) {
                        if tryConnectLink(candidate, acquired: true) {
                            routingPolicy.recordSticky(host: host, link: candidate)
                            break
                        }
                    } else {
                        break
                    }
                }
            }
        }

        // 4. Unbound OS fallback (never leave user offline)
        if outboundSock < 0 {
            do {
                outboundSock = try connectUnbound(ips: resolvedIPs, port: port, family: family)
            } catch {
                onRefused(0x04)
                throw error
            }
        }

        stateLock.lock()
        liveSockets.insert(outboundSock)
        let displayLink = activeLinkID?.name ?? "direct"
        activeFlowTable[flowID] = ActiveFlowInfo(
            id: flowID,
            host: host,
            port: port,
            link: displayLink,
            proto: proto,
            rxBytes: 0,
            txBytes: 0,
            matchedRule: matchedRule,
            startedAt: startTime
        )
        if let name = activeLinkID?.name {
            activeFlowsByLink[name, default: 0] += 1
        }
        stateLock.unlock()

        defer {
            stateLock.lock()
            liveSockets.remove(outboundSock)
            if let name = activeLinkID?.name {
                activeFlowsByLink[name] = max(0, (activeFlowsByLink[name] ?? 1) - 1)
            }
            stateLock.unlock()
            close(outboundSock)
        }

        var succeeded = false
        var finalRx: UInt64 = 0
        var finalTx: UInt64 = 0

        defer {
            if let linkID = activeLinkID, acquiredFromScheduler {
                scheduler.release(
                    linkID,
                    family: family,
                    bytesIn: 0, // already flushed live during pump()
                    bytesOut: 0,
                    elapsed: max(0.05, Date().timeIntervalSince(startTime)),
                    succeeded: succeeded
                )
            }
        }

        try onConnected()

        if let initialPayload, !initialPayload.isEmpty {
            let written = initialPayload.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return 0 }
                return writeExactRaw(outboundSock, base: base, count: initialPayload.count)
            }
            if written <= 0 { return }
            finalTx &+= UInt64(written)
            flushBytes(flowID: flowID, linkName: activeLinkID?.name, rxDelta: 0, txDelta: UInt64(written))
        }

        let (tx, rx) = pump(
            clientSock: clientSock,
            outboundSock: outboundSock,
            flowID: flowID,
            linkName: activeLinkID?.name
        )
        finalTx &+= tx
        finalRx &+= rx
        succeeded = true

        // Update EWMA throughput sample on completion using total bytes already flushed live.
        if let linkID = activeLinkID, acquiredFromScheduler, (finalRx &+ finalTx) > 0 {
            let elapsed = max(0.05, Date().timeIntervalSince(startTime))
            scheduler.recordThroughput(linkID, totalBytes: finalRx &+ finalTx, elapsed: elapsed)
        }
    }

    // MARK: - Socket Connect (IP_BOUND_IF / IPV6_BOUND_IF)

    private func connectBound(
        ips: [String],
        port: UInt16,
        interfaceName: String,
        family: AddressFamily
    ) throws -> Int32 {
        let ifIndex = if_nametoindex(interfaceName)
        guard ifIndex > 0 else {
            throw LocalProxyError.interfaceBindFailed(interfaceName, ENXIO)
        }

        let ordered = orderIPs(ips, preferV6: family == .v6)
        var lastError: Int32 = ECONNREFUSED

        for ip in ordered {
            guard let (sock, addrData, addrLen, isV6) = makeSocketAndAddress(ip: ip, port: port) else {
                continue
            }

            #if canImport(Darwin)
            var one: Int32 = 1
            setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))

            var indexVar = ifIndex
            let level = isV6 ? IPPROTO_IPV6 : IPPROTO_IP
            let optName = isV6 ? IPV6_BOUND_IF : IP_BOUND_IF
            if setsockopt(sock, Int32(level), Int32(optName), &indexVar, socklen_t(MemoryLayout<UInt32>.size)) != 0 {
                lastError = errno
                close(sock)
                continue
            }
            #endif

            let (ok, err) = nonBlockingConnect(sock: sock, addrData: addrData, addrLen: addrLen, timeoutSeconds: 2.0)
            if ok { return sock }
            lastError = err
            close(sock)
        }

        throw LocalProxyError.posix(lastError, "connect via \(interfaceName) failed")
    }

    private func connectUnbound(ips: [String], port: UInt16, family: AddressFamily) throws -> Int32 {
        let ordered = orderIPs(ips, preferV6: family == .v6)
        var lastError: Int32 = ECONNREFUSED

        for ip in ordered {
            guard let (sock, addrData, addrLen, _) = makeSocketAndAddress(ip: ip, port: port) else {
                continue
            }

            #if canImport(Darwin)
            var one: Int32 = 1
            setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
            #endif

            let (ok, err) = nonBlockingConnect(sock: sock, addrData: addrData, addrLen: addrLen, timeoutSeconds: 3.0)
            if ok { return sock }
            lastError = err
            close(sock)
        }

        throw LocalProxyError.posix(lastError, "direct connect failed")
    }

    private func orderIPs(_ ips: [String], preferV6: Bool) -> [String] {
        // Dual-stack Indian mobile hotspots often advertise broken IPv6 routes; prefer IPv4 unless target is v6.
        let v4 = ips.filter { !$0.contains(":") }
        let v6 = ips.filter { $0.contains(":") }
        return preferV6 ? (v6 + v4) : (v4 + v6)
    }

    private func makeSocketAndAddress(ip: String, port: UInt16) -> (Int32, Data, socklen_t, Bool)? {
        if ip.contains(":") {
            var addr = sockaddr_in6()
            addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            addr.sin6_family = sa_family_t(AF_INET6)
            addr.sin6_port = port.bigEndian
            guard ip.withCString({ inet_pton(AF_INET6, $0, &addr.sin6_addr) }) == 1 else { return nil }
            let sock = socket(AF_INET6, SOCK_STREAM, IPPROTO_TCP)
            guard sock >= 0 else { return nil }
            let data = withUnsafeBytes(of: &addr) { Data($0) }
            return (sock, data, socklen_t(MemoryLayout<sockaddr_in6>.size), true)
        } else {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            guard ip.withCString({ inet_pton(AF_INET, $0, &addr.sin_addr) }) == 1 else { return nil }
            let sock = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
            guard sock >= 0 else { return nil }
            let data = withUnsafeBytes(of: &addr) { Data($0) }
            return (sock, data, socklen_t(MemoryLayout<sockaddr_in>.size), false)
        }
    }

    private func nonBlockingConnect(
        sock: Int32,
        addrData: Data,
        addrLen: socklen_t,
        timeoutSeconds: Double
    ) -> (Bool, Int32) {
        let flags = fcntl(sock, F_GETFL, 0)
        guard flags >= 0, fcntl(sock, F_SETFL, flags | O_NONBLOCK) == 0 else {
            return (false, errno)
        }

        let res = addrData.withUnsafeBytes { raw -> Int32 in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: sockaddr.self) else { return -1 }
            return connect(sock, ptr, addrLen)
        }

        if res == 0 {
            _ = fcntl(sock, F_SETFL, flags)
            return (true, 0)
        }
        if errno != EINPROGRESS {
            return (false, errno)
        }

        var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
        let pollRes = poll(&pfd, 1, Int32(max(100, timeoutSeconds * 1000)))
        guard pollRes > 0 else {
            return (false, pollRes == 0 ? ETIMEDOUT : errno)
        }

        var soErr: Int32 = 0
        var errLen = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(sock, SOL_SOCKET, SO_ERROR, &soErr, &errLen) == 0 else {
            return (false, errno)
        }
        guard soErr == 0 else {
            return (false, soErr)
        }

        _ = fcntl(sock, F_SETFL, flags)
        return (true, 0)
    }

    // MARK: - Bidirectional Pump with Batched Counter Flushing

    private func pump(
        clientSock: Int32,
        outboundSock: Int32,
        flowID: UInt64,
        linkName: String?
    ) -> (txBytes: UInt64, rxBytes: UInt64) {
        var totalTx: UInt64 = 0
        var totalRx: UInt64 = 0
        var pendingTx: UInt64 = 0
        var pendingRx: UInt64 = 0
        var lastFlush = CFAbsoluteTimeGetCurrent()
        let flushThreshold: UInt64 = 128 * 1024
        let bufSize = config.bufferSize
        var buffer = [UInt8](repeating: 0, count: bufSize)

        var fds = [
            pollfd(fd: clientSock, events: Int16(POLLIN), revents: 0),
            pollfd(fd: outboundSock, events: Int16(POLLIN), revents: 0)
        ]

        var openClient = true
        var openOutbound = true

        func maybeFlush(force: Bool = false) {
            let now = CFAbsoluteTimeGetCurrent()
            if force || (pendingTx + pendingRx) >= flushThreshold || (now - lastFlush) >= 0.25 {
                if pendingTx > 0 || pendingRx > 0 {
                    flushBytes(flowID: flowID, linkName: linkName, rxDelta: pendingRx, txDelta: pendingTx)
                    pendingTx = 0
                    pendingRx = 0
                }
                lastFlush = now
            }
        }

        while openClient || openOutbound {
            fds[0].events = openClient ? Int16(POLLIN) : 0
            fds[1].events = openOutbound ? Int16(POLLIN) : 0
            fds[0].revents = 0
            fds[1].revents = 0

            let pollRes = poll(&fds, 2, 15_000)
            if pollRes == 0 {
                maybeFlush(force: true)
                if !isServerRunning { break }
                continue
            }
            guard pollRes > 0 else {
                if errno == EINTR { continue }
                break
            }

            if openClient && (fds[0].revents & Int16(POLLIN)) != 0 {
                let n = recv(clientSock, &buffer, bufSize, 0)
                if n > 0 {
                    let written = buffer.withUnsafeBytes { ptr -> Int in
                        guard let base = ptr.baseAddress else { return 0 }
                        return writeExactRaw(outboundSock, base: base, count: n)
                    }
                    if written > 0 {
                        totalTx &+= UInt64(written)
                        pendingTx &+= UInt64(written)
                    } else {
                        break
                    }
                } else {
                    openClient = false
                    shutdown(outboundSock, SHUT_WR)
                }
            }

            if openOutbound && (fds[1].revents & Int16(POLLIN)) != 0 {
                let n = recv(outboundSock, &buffer, bufSize, 0)
                if n > 0 {
                    let written = buffer.withUnsafeBytes { ptr -> Int in
                        guard let base = ptr.baseAddress else { return 0 }
                        return writeExactRaw(clientSock, base: base, count: n)
                    }
                    if written > 0 {
                        totalRx &+= UInt64(written)
                        pendingRx &+= UInt64(written)
                    } else {
                        break
                    }
                } else {
                    openOutbound = false
                    shutdown(clientSock, SHUT_WR)
                }
            }

            if (fds[0].revents & (Int16(POLLHUP) | Int16(POLLERR))) != 0 {
                openClient = false
                shutdown(outboundSock, SHUT_WR)
            }
            if (fds[1].revents & (Int16(POLLHUP) | Int16(POLLERR))) != 0 {
                openOutbound = false
                shutdown(clientSock, SHUT_WR)
            }

            maybeFlush()
        }

        maybeFlush(force: true)
        return (totalTx, totalRx)
    }

    private func flushBytes(flowID: UInt64, linkName: String?, rxDelta: UInt64, txDelta: UInt64) {
        stateLock.lock()
        bytesRx &+= rxDelta
        bytesTx &+= txDelta
        if let name = linkName {
            bytesRxByLink[name, default: 0] &+= rxDelta
            bytesTxByLink[name, default: 0] &+= txDelta
        }
        if var info = activeFlowTable[flowID] {
            info.rxBytes &+= rxDelta
            info.txBytes &+= txDelta
            activeFlowTable[flowID] = info
        }
        stateLock.unlock()

        if let name = linkName {
            scheduler.addBytes(LinkID(name), bytesIn: rxDelta, bytesOut: txDelta)
            usageTracker?.record(link: name, bytes: rxDelta &+ txDelta)
        }
    }

    private func recordLastError(_ message: String) {
        stateLock.lock()
        lastErr = message
        stateLock.unlock()
    }

    // MARK: - Helpers

    private static func parseHostPort(_ authority: String, defaultPort: UInt16) -> (String, UInt16)? {
        if authority.hasPrefix("["), let closeBracket = authority.firstIndex(of: "]") {
            let host = String(authority[authority.index(after: authority.startIndex)..<closeBracket])
            let after = authority[authority.index(after: closeBracket)...]
            if after.hasPrefix(":"), let p = UInt16(after.dropFirst()) {
                return (host, p)
            }
            return (host, defaultPort)
        }
        if let colon = authority.lastIndex(of: ":"), let p = UInt16(authority[authority.index(after: colon)...]) {
            let host = String(authority[..<colon])
            return host.isEmpty ? nil : (host, p)
        }
        return authority.isEmpty ? nil : (authority, defaultPort)
    }

    private func readExact(socket: Int32, count: Int) throws -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: count)
        var readSoFar = 0
        while readSoFar < count {
            let n = recv(socket, &buffer[readSoFar], count - readSoFar, 0)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else {
                throw LocalProxyError.posix(ECONNRESET, "connection reset")
            }
            readSoFar += n
        }
        return buffer
    }

    private func writeExact(socket: Int32, data: [UInt8]) throws {
        let written = data.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return 0 }
            return writeExactRaw(socket, base: base, count: data.count)
        }
        guard written == data.count else {
            throw LocalProxyError.posix(EPIPE, "write failed")
        }
    }

    private func writeExactRaw(_ sock: Int32, base: UnsafeRawPointer, count: Int) -> Int {
        var written = 0
        while written < count {
            let n = write(sock, base.advanced(by: written), count - written)
            if n < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
                    if poll(&pfd, 1, 5_000) > 0 { continue }
                }
                return written
            }
            if n == 0 { return written }
            written += n
        }
        return written
    }
}
