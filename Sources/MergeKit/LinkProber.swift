import Darwin
import Foundation

/// Background TCP health & RTT prober bound directly to each physical interface.
///
/// Catches silent dead uplinks (e.g., Wi-Fi connected to a router whose fiber went down,
/// or a phone whose cellular data expired) before user apps stall waiting on timeouts.
public final class LinkProber: @unchecked Sendable {
    private let scheduler: Scheduler
    private let targets: [(host: String, port: UInt16)] = [
        ("1.1.1.1", 443),
        ("8.8.8.8", 443)
    ]
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "dev.parth.netwich.prober", qos: .utility)
    private let lock = NSLock()
    private var isRunning = false
    private var isProbing = false

    public var interval: TimeInterval
    public var onUpdate: (@Sendable () -> Void)?

    public init(scheduler: Scheduler, interval: TimeInterval = 12) {
        self.scheduler = scheduler
        self.interval = interval
    }

    public func start() {
        lock.lock()
        guard !isRunning else {
            lock.unlock()
            return
        }
        isRunning = true
        lock.unlock()

        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + 1.5, repeating: interval, leeway: .seconds(2))
        source.setEventHandler { [weak self] in
            self?.probeAll()
        }
        source.resume()
        timer = source
    }

    public func stop() {
        lock.lock()
        isRunning = false
        let t = timer
        timer = nil
        lock.unlock()
        t?.cancel()
    }

    public func probeNow() {
        queue.async { [weak self] in
            self?.probeAll()
        }
    }

    private func probeAll() {
        lock.lock()
        guard isRunning, !isProbing else {
            lock.unlock()
            return
        }
        isProbing = true
        lock.unlock()

        defer {
            lock.lock()
            isProbing = false
            lock.unlock()
        }

        let links = scheduler.snapshot().filter { $0.isEnabled && $0.role != .disabled }
        guard !links.isEmpty else { return }

        let group = DispatchGroup()
        for link in links {
            group.enter()
            DispatchQueue.global(qos: .utility).async { [weak self] in
                defer { group.leave() }
                guard let self else { return }
                let outcome = Self.tcpProbe(interface: link.id.name, targets: self.targets, timeoutSeconds: 2.0)
                if let rtt = outcome.rttMs {
                    self.scheduler.probeResult(link.id, ok: true, rttMs: rtt)
                } else {
                    self.scheduler.probeResult(link.id, ok: false, error: outcome.error)
                }
            }
        }
        _ = group.wait(timeout: .now() + 6)
        onUpdate?()
    }

    /// Performs a fast non-blocking TCP handshake bound to `interface` via `IP_BOUND_IF`.
    public static func tcpProbe(
        interface: String,
        targets: [(host: String, port: UInt16)] = [("1.1.1.1", 443), ("8.8.8.8", 443)],
        timeoutSeconds: Double = 2.0
    ) -> (rttMs: Double?, error: String?) {
        let ifIndex = if_nametoindex(interface)
        guard ifIndex > 0 else {
            return (nil, "Interface \(interface) not found")
        }

        var lastError = "Timed out"
        for target in targets {
            let sock = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
            guard sock >= 0 else {
                lastError = "Socket error (\(errno))"
                continue
            }

            var nosigpipe: Int32 = 1
            setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))

            var indexVar = ifIndex
            guard setsockopt(sock, IPPROTO_IP, IP_BOUND_IF, &indexVar, socklen_t(MemoryLayout<UInt32>.size)) == 0 else {
                lastError = "Bind failed (errno \(errno))"
                close(sock)
                continue
            }

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = target.port.bigEndian
            guard inet_pton(AF_INET, target.host, &addr.sin_addr) == 1 else {
                close(sock)
                continue
            }

            let flags = fcntl(sock, F_GETFL, 0)
            guard flags >= 0, fcntl(sock, F_SETFL, flags | O_NONBLOCK) == 0 else {
                close(sock)
                continue
            }

            let start = CFAbsoluteTimeGetCurrent()
            let res = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }

            if res == 0 {
                let rtt = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                close(sock)
                return (rtt, nil)
            }

            if errno != EINPROGRESS {
                lastError = String(cString: strerror(errno))
                close(sock)
                continue
            }

            var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
            let pollRes = poll(&pfd, 1, Int32(max(200, timeoutSeconds * 1000)))
            if pollRes > 0 {
                var soErr: Int32 = 0
                var len = socklen_t(MemoryLayout<Int32>.size)
                if getsockopt(sock, SOL_SOCKET, SO_ERROR, &soErr, &len) == 0, soErr == 0 {
                    let rtt = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                    close(sock)
                    return (rtt, nil)
                } else {
                    lastError = String(cString: strerror(soErr == 0 ? ECONNREFUSED : soErr))
                }
            } else {
                lastError = "Connection timed out"
            }
            close(sock)
        }
        return (nil, lastError)
    }
}
