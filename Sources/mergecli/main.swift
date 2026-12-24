import Foundation
import MergeKit

/// Headless CLI for Netwich: inspect links, run diagnostics, start the multi-protocol
/// SOCKS5/HTTP proxy, verify SHA-256 hashes, or download files across links.
let arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.first ?? "links"

switch command {
case "links":
    let addresses = InterfaceScanner.scan().sorted { $0.key < $1.key }
    print("INTERFACE  UP   IPv4                     IPv6")
    for (name, entry) in addresses {
        guard InterfaceScanner.hasRoutableAddress(entry) else { continue }
        let virtual = InterfaceScanner.isVirtual(name) ? " (virtual, ignored)" : ""
        let v4 = entry.v4.joined(separator: ",")
        let v6 = entry.v6.joined(separator: ",")
        print("\(name.padding(toLength: 10, withPad: " ", startingAt: 0)) \(entry.isUp ? "up " : "dn ")  \(v4.padding(toLength: 24, withPad: " ", startingAt: 0)) \(v6)\(virtual)")
    }

case "sched":
    let scheduler = Scheduler()
    scheduler.setCandidates([
        LinkCandidate(id: LinkID("en0"), kind: .wifi, supportsV4: true, supportsV6: true, manualWeightMbps: 300),
        LinkCandidate(id: LinkID("feth0"), kind: .cellular, supportsV4: true, supportsV6: false, manualWeightMbps: 40),
    ])
    var counts: [String: Int] = [:]
    for _ in 0..<100 {
        if let id = scheduler.acquire(.v4) {
            counts[id.name, default: 0] += 1
        }
    }
    for (name, count) in counts.sorted(by: { $0.key < $1.key }) {
        print("\(name): \(count) of 100 flows")
    }
    print("v6 flows always land on en0:", scheduler.acquire(.v6)?.name ?? "none")

case "diagnose":
    let addresses = InterfaceScanner.scan()
    let physical = addresses
        .filter { !InterfaceScanner.isVirtual($0.key) && InterfaceScanner.hasRoutableAddress($0.value) }
        .map(\.key)
        .sorted()
    guard !physical.isEmpty else {
        print("No active physical adapters found.")
        exit(0)
    }
    let sem = DispatchSemaphore(value: 0)
    Task {
        var results: [AdapterDiagnostic] = []
        for name in physical {
            let label = name.hasPrefix("feth") ? "USB Tether" : (name == "en0" ? "Wi-Fi" : "Adapter")
            results.append(await NetworkDiagnostics.inspect(interface: name, displayName: label))
        }
        print(NetworkDiagnostics.formatReport(mode: .stack, dnsProvider: .system, diagnostics: results))
        sem.signal()
    }
    sem.wait()

case "systemproxy":
    let manager = SystemProxyManager()
    for service in manager.listServices() {
        let status = manager.getStatus(for: service)
        print("  - \(service): SOCKS Enabled=\(status.isEnabled), Server=\(status.server), Port=\(status.port)")
    }

case "proxy":
    let scheduler = Scheduler()
    let inventory = LinkInventory()
    inventory.onChange = { candidates in
        scheduler.setCandidates(candidates)
    }
    inventory.start()
    Thread.sleep(forTimeInterval: 0.2)
    scheduler.setCandidates(inventory.current)

    var port: UInt16 = 1080
    var mode: AggregationMode = .stack
    var dns: DNSProvider = .system
    var i = 1
    while i < arguments.count {
        switch arguments[i] {
        case "--port" where i + 1 < arguments.count:
            port = UInt16(arguments[i + 1]) ?? 1080
            i += 1
        case "--mode" where i + 1 < arguments.count:
            mode = AggregationMode(rawValue: arguments[i + 1]) ?? .stack
            i += 1
        case "--dns" where i + 1 < arguments.count:
            dns = DNSProvider(rawValue: arguments[i + 1]) ?? .system
            i += 1
        default:
            break
        }
        i += 1
    }

    let policy = RoutingPolicy(mode: mode)
    let resolver = DNSResolver(provider: dns)
    let server = LocalProxyServer(config: .init(port: port), scheduler: scheduler, routingPolicy: policy, dnsResolver: resolver)
    let prober = LinkProber(scheduler: scheduler)
    prober.start()

    do {
        try server.start()
        print("Netwich SOCKS5 + HTTP proxy listening on 127.0.0.1:\(port) (mode: \(mode.rawValue), dns: \(dns.rawValue))")
        print("Press Ctrl+C to stop.")
        RunLoop.current.run()
    } catch {
        print("Failed to start proxy: \(error)")
        exit(1)
    }

case "sha256":
    guard arguments.count > 1 else {
        print("usage: mergecli sha256 <file>")
        exit(1)
    }
    let url = URL(fileURLWithPath: arguments[1])
    if let hash = DownloadManager.computeHash(of: url) {
        print(hash)
    } else {
        print("Could not read file: \(url.path)")
        exit(1)
    }

case "download":
    guard arguments.count > 1, let url = URL(string: arguments[1]) else {
        print("usage: mergecli download <url>")
        exit(1)
    }
    let manager = DownloadManager()
    let item = manager.addDownload(url: url)
    print("Started download: \(url.absoluteString)")
    while item.status.isActive {
        Thread.sleep(forTimeInterval: 0.5)
        let percent = String(format: "%.1f%%", item.progress * 100)
        print("\rProgress: \(percent) (\(item.downloadedBytes)/\(item.totalBytes) bytes, splits: \(item.stolenSplits)) - \(item.status.title)", terminator: "")
        fflush(stdout)
    }
    print("\nFinished: \(item.status.title)")
    if item.status == .completed {
        print("Saved to: \(item.destinationFileURL.path)")
    }

default:
    print("usage: mergecli [links|sched|diagnose|systemproxy|proxy [--port N] [--mode stack|failover|sticky|dataSaver] [--dns system|cloudflare|google|quad9]|sha256 <file>|download <url>]")
}
