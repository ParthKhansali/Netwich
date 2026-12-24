import Darwin
import Foundation

/// DNS resolution mode. Encrypted DoH helps bypass ISP DNS poisoning, throttling,
/// and slow carrier DNS lookups common on mobile networks.
public enum DNSProvider: String, Codable, Sendable, CaseIterable, Identifiable {
    case system
    case cloudflare
    case google
    case quad9

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "System (cached)"
        case .cloudflare: return "Cloudflare DoH (1.1.1.1)"
        case .google: return "Google DoH (8.8.8.8)"
        case .quad9: return "Quad9 DoH (9.9.9.9)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .system: return "System"
        case .cloudflare: return "1.1.1.1"
        case .google: return "8.8.8.8"
        case .quad9: return "9.9.9.9"
        }
    }

    public var endpoint: URL? {
        switch self {
        case .system: return nil
        case .cloudflare: return URL(string: "https://1.1.1.1/dns-query")
        case .google: return URL(string: "https://8.8.8.8/dns-query")
        case .quad9: return URL(string: "https://9.9.9.9/dns-query")
        }
    }
}

/// Fast TTL-aware DNS cache with optional RFC 8484 DNS-over-HTTPS resolution and automatic
/// fallback to system `getaddrinfo`.
public final class DNSResolver: @unchecked Sendable {
    public struct ResolvedAddresses: Sendable, Equatable {
        public var v4: [String]
        public var v6: [String]
        public var expiresAt: Date
        public var fromDoH: Bool

        public init(v4: [String], v6: [String], expiresAt: Date, fromDoH: Bool) {
            self.v4 = v4
            self.v6 = v6
            self.expiresAt = expiresAt
            self.fromDoH = fromDoH
        }
    }

    private let lock = NSLock()
    private var providerStorage: DNSProvider
    private var cache: [String: ResolvedAddresses] = [:]
    private let maxEntries = 1024
    private let negativeTTL: TimeInterval = 10
    private let maxTTL: TimeInterval = 600
    private let session: URLSession
    private let now: () -> Date

    public init(provider: DNSProvider = .system, now: @escaping () -> Date = Date.init) {
        self.providerStorage = provider
        self.now = now
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.5
        config.timeoutIntervalForResource = 3.0
        config.connectionProxyDictionary = [:] // Never recurse through our own local proxy.
        self.session = URLSession(configuration: config)
    }

    public var provider: DNSProvider {
        get {
            lock.lock()
            defer { lock.unlock() }
            return providerStorage
        }
        set {
            lock.lock()
            if providerStorage != newValue {
                providerStorage = newValue
                cache.removeAll()
            }
            lock.unlock()
        }
    }

    public func clearCache() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
    }

    public var cacheCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return cache.count
    }

    /// Resolves `host` synchronously (blocking only on cache miss) for the socket accept path.
    public func resolve(host: String, preferV6: Bool = false) -> [String] {
        if Self.isIPLiteral(host) {
            return [host]
        }
        let key = host.lowercased()
        let currentTime = now()

        lock.lock()
        if let entry = cache[key], entry.expiresAt > currentTime {
            lock.unlock()
            return preferV6 ? (entry.v6 + entry.v4) : (entry.v4 + entry.v6)
        }
        let activeProvider = providerStorage
        lock.unlock()

        var resolved: ResolvedAddresses?
        if activeProvider != .system, let endpoint = activeProvider.endpoint {
            resolved = queryDoH(host: key, endpoint: endpoint)
        }
        if resolved == nil || ((resolved?.v4.isEmpty ?? true) && (resolved?.v6.isEmpty ?? true)) {
            resolved = querySystem(host: key)
        }

        guard let final = resolved else { return [] }
        lock.lock()
        if cache.count >= maxEntries {
            cache = cache.filter { $0.value.expiresAt > currentTime }
            if cache.count >= maxEntries, let victim = cache.keys.first {
                cache.removeValue(forKey: victim)
            }
        }
        cache[key] = final
        lock.unlock()

        return preferV6 ? (final.v6 + final.v4) : (final.v4 + final.v6)
    }

    // MARK: - System resolver

    private func querySystem(host: String) -> ResolvedAddresses {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM

        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let head = res else {
            return ResolvedAddresses(v4: [], v6: [], expiresAt: now().addingTimeInterval(negativeTTL), fromDoH: false)
        }
        defer { freeaddrinfo(head) }

        var v4: [String] = []
        var v6: [String] = []
        var ptr: UnsafeMutablePointer<addrinfo>? = head
        while let current = ptr {
            let info = current.pointee
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(info.ai_addr, info.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: buffer)
                if info.ai_family == AF_INET, !v4.contains(ip) {
                    v4.append(ip)
                } else if info.ai_family == AF_INET6, !v6.contains(ip) {
                    v6.append(ip)
                }
            }
            ptr = info.ai_next
        }

        let ttl: TimeInterval = (v4.isEmpty && v6.isEmpty) ? negativeTTL : 120
        return ResolvedAddresses(v4: v4, v6: v6, expiresAt: now().addingTimeInterval(ttl), fromDoH: false)
    }

    // MARK: - RFC 8484 DoH

    private func queryDoH(host: String, endpoint: URL) -> ResolvedAddresses? {
        guard let wire = Self.encodeQuery(host: host, qtype: 1) else { return nil }
        guard let (v4, ttl4) = performDoH(wire: wire, endpoint: endpoint) else { return nil }
        let ttl = min(maxTTL, max(15, Double(ttl4)))
        return ResolvedAddresses(v4: v4, v6: [], expiresAt: now().addingTimeInterval(ttl), fromDoH: true)
    }

    private func performDoH(wire: Data, endpoint: URL) -> ([String], UInt32)? {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = wire
        request.setValue("application/dns-message", forHTTPHeaderField: "Content-Type")
        request.setValue("application/dns-message", forHTTPHeaderField: "Accept")

        final class Box: @unchecked Sendable {
            var data: Data?
            var status: Int = 0
        }
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        let task = session.dataTask(with: request) { data, response, _ in
            box.data = data
            box.status = (response as? HTTPURLResponse)?.statusCode ?? 0
            sem.signal()
        }
        task.resume()
        if sem.wait(timeout: .now() + 2.5) == .timedOut {
            task.cancel()
            return nil
        }
        guard box.status == 200, let payload = box.data else { return nil }
        return Self.decodeAddresses(from: payload)
    }

    // MARK: - RFC 1035 wire codec (unit-tested)

    /// Encodes a minimal single-question DNS wire query (`qtype = 1` for A, `28` for AAAA).
    public static func encodeQuery(host: String, qtype: UInt16 = 1, id: UInt16 = 0x1337) -> Data? {
        let labels = host.trimmingCharacters(in: CharacterSet(charactersIn: ".")).split(separator: ".")
        guard !labels.isEmpty else { return nil }

        var data = Data()
        data.append(contentsOf: [UInt8(id >> 8), UInt8(id & 0xFF)]) // ID
        data.append(contentsOf: [0x01, 0x00]) // RD=1 standard query
        data.append(contentsOf: [0x00, 0x01]) // QDCOUNT=1
        data.append(contentsOf: [0x00, 0x00]) // ANCOUNT=0
        data.append(contentsOf: [0x00, 0x00]) // NSCOUNT=0
        data.append(contentsOf: [0x00, 0x00]) // ARCOUNT=0

        for label in labels {
            let utf8 = Array(label.utf8)
            guard !utf8.isEmpty, utf8.count <= 63 else { return nil }
            data.append(UInt8(utf8.count))
            data.append(contentsOf: utf8)
        }
        data.append(0x00)
        data.append(contentsOf: [UInt8(qtype >> 8), UInt8(qtype & 0xFF)])
        data.append(contentsOf: [0x00, 0x01]) // QCLASS=IN
        return data
    }

    /// Extracts A / AAAA records and the minimum TTL from an RFC 1035 response packet.
    public static func decodeAddresses(from response: Data) -> ([String], UInt32)? {
        let bytes = [UInt8](response)
        guard bytes.count >= 12 else { return nil }

        let qdCount = Int(bytes[4]) << 8 | Int(bytes[5])
        let anCount = Int(bytes[6]) << 8 | Int(bytes[7])
        var offset = 12

        func skipName() -> Bool {
            var jumps = 0
            while offset < bytes.count {
                let len = bytes[offset]
                if len == 0 {
                    offset += 1
                    return true
                }
                if (len & 0xC0) == 0xC0 {
                    guard offset + 1 < bytes.count else { return false }
                    offset += 2
                    return true
                }
                offset += 1 + Int(len)
                jumps += 1
                if jumps > 128 { return false }
            }
            return false
        }

        for _ in 0..<qdCount {
            guard skipName(), offset + 4 <= bytes.count else { return nil }
            offset += 4 // QTYPE + QCLASS
        }

        var addresses: [String] = []
        var minTTL: UInt32 = 300

        for _ in 0..<anCount {
            guard skipName(), offset + 10 <= bytes.count else { break }
            let rtype = UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
            let rclass = UInt16(bytes[offset + 2]) << 8 | UInt16(bytes[offset + 3])
            let ttl = (UInt32(bytes[offset + 4]) << 24)
                | (UInt32(bytes[offset + 5]) << 16)
                | (UInt32(bytes[offset + 6]) << 8)
                | UInt32(bytes[offset + 7])
            let rdLength = Int(bytes[offset + 8]) << 8 | Int(bytes[offset + 9])
            offset += 10
            guard offset + rdLength <= bytes.count else { break }

            if rclass == 1 {
                if rtype == 1 && rdLength == 4 {
                    let ip = "\(bytes[offset]).\(bytes[offset + 1]).\(bytes[offset + 2]).\(bytes[offset + 3])"
                    addresses.append(ip)
                    minTTL = min(minTTL, ttl)
                } else if rtype == 28 && rdLength == 16 {
                    var addr6 = in6_addr()
                    withUnsafeMutableBytes(of: &addr6) { ptr in
                        ptr.copyBytes(from: bytes[offset..<(offset + 16)])
                    }
                    var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                    if inet_ntop(AF_INET6, &addr6, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
                        addresses.append(String(cString: buf))
                        minTTL = min(minTTL, ttl)
                    }
                }
            }
            offset += rdLength
        }

        return (addresses, minTTL)
    }

    public static func isIPLiteral(_ host: String) -> Bool {
        let stripped = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        var v4 = in_addr()
        if stripped.withCString({ inet_pton(AF_INET, $0, &v4) }) == 1 { return true }
        var v6 = in6_addr()
        if stripped.withCString({ inet_pton(AF_INET6, $0, &v6) }) == 1 { return true }
        return false
    }
}
