import Foundation

/// Per-adapter diagnostic snapshot covering gateway, public IP, latency, jitter,
/// captive portal detection, DNS status, and optional download throughput.
public struct AdapterDiagnostic: Sendable, Identifiable, Equatable {
    public var id: String { interface }
    public var interface: String
    public var displayName: String
    public var gateway: String?
    public var hasScopedRoute: Bool
    public var publicIP: String?
    public var rttMs: Double?
    public var jitterMs: Double?
    public var packetLossPercent: Double
    public var captivePortalDetected: Bool
    public var dnsStatus: String
    public var healthNote: String
    public var checkedAt: Date

    public init(
        interface: String,
        displayName: String,
        gateway: String? = nil,
        hasScopedRoute: Bool = false,
        publicIP: String? = nil,
        rttMs: Double? = nil,
        jitterMs: Double? = nil,
        packetLossPercent: Double = 0,
        captivePortalDetected: Bool = false,
        dnsStatus: String = "Unknown",
        healthNote: String = "",
        checkedAt: Date = Date()
    ) {
        self.interface = interface
        self.displayName = displayName
        self.gateway = gateway
        self.hasScopedRoute = hasScopedRoute
        self.publicIP = publicIP
        self.rttMs = rttMs
        self.jitterMs = jitterMs
        self.packetLossPercent = packetLossPercent
        self.captivePortalDetected = captivePortalDetected
        self.dnsStatus = dnsStatus
        self.healthNote = healthNote
        self.checkedAt = checkedAt
    }

    public var isHealthy: Bool {
        !captivePortalDetected && packetLossPercent < 100 && rttMs != nil
    }
}

public enum NetworkDiagnostics {
    /// Runs a full non-destructive diagnostic sweep for a single interface.
    public static func inspect(interface: String, displayName: String) async -> AdapterDiagnostic {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let gateway = ScopedRouteManager.shared.discoverGateway(for: interface)
                let scoped = ScopedRouteManager.shared.hasScopedRoute(for: interface)

                // 1. Measure RTT + jitter + loss over 4 fast TCP probes
                var samples: [Double] = []
                for _ in 0..<4 {
                    let result = LinkProber.tcpProbe(interface: interface, timeoutSeconds: 1.8)
                    if let rtt = result.rttMs {
                        samples.append(rtt)
                    }
                    Thread.sleep(forTimeInterval: 0.08)
                }

                let loss = Double(4 - samples.count) / 4.0 * 100.0
                let avgRTT = samples.isEmpty ? nil : samples.reduce(0, +) / Double(samples.count)
                var jitter: Double?
                if samples.count >= 2 {
                    var diffs: [Double] = []
                    for idx in 1..<samples.count {
                        diffs.append(abs(samples[idx] - samples[idx - 1]))
                    }
                    jitter = diffs.reduce(0, +) / Double(diffs.count)
                }

                // 2. Public IP check via curl --interface (tiny ~15 byte response)
                let publicIP = curlText(
                    interface: interface,
                    url: "https://api.ipify.org",
                    maxTime: 4
                ).flatMap { text in
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    return DNSResolver.isIPLiteral(trimmed) ? trimmed : nil
                }

                // 3. Captive portal check (Apple hotspot-detect expects "Success")
                var captive = false
                if let body = curlText(
                    interface: interface,
                    url: "http://captive.apple.com/hotspot-detect.html",
                    maxTime: 3
                ) {
                    let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !trimmed.isEmpty && !trimmed.contains("success") {
                        captive = true
                    }
                }

                // 4. DNS latency comparison (system vs Cloudflare DoH)
                let dnsStart = CFAbsoluteTimeGetCurrent()
                let sysResolver = DNSResolver(provider: .system)
                let sysIPs = sysResolver.resolve(host: "github.com")
                let sysMs = (CFAbsoluteTimeGetCurrent() - dnsStart) * 1000.0
                let dnsStatus: String
                if sysIPs.isEmpty {
                    dnsStatus = "System DNS failed, try DoH (1.1.1.1)"
                } else {
                    dnsStatus = String(format: "OK (%.0f ms)", sysMs)
                }

                let note: String
                if captive {
                    note = "Captive portal detected. Open a browser to sign in."
                } else if avgRTT == nil {
                    note = "No internet response on this adapter."
                } else if !scoped {
                    note = "Active, no scoped route flag (IP_BOUND_IF may fall back on some networks)."
                } else if loss > 20 {
                    note = "High packet loss. Consider setting as Backup."
                } else if (jitter ?? 0) > 25 {
                    note = "Noticeable jitter. Pin video calls to a steadier link."
                } else {
                    note = "Healthy and ready to stack."
                }

                continuation.resume(
                    returning: AdapterDiagnostic(
                        interface: interface,
                        displayName: displayName,
                        gateway: gateway,
                        hasScopedRoute: scoped,
                        publicIP: publicIP,
                        rttMs: avgRTT,
                        jitterMs: jitter,
                        packetLossPercent: loss,
                        captivePortalDetected: captive,
                        dnsStatus: dnsStatus,
                        healthNote: note
                    )
                )
            }
        }
    }

    public static func formatReport(
        mode: AggregationMode,
        dnsProvider: DNSProvider,
        diagnostics: [AdapterDiagnostic]
    ) -> String {
        var lines: [String] = []
        lines.append("Netwich Diagnostic Report")
        lines.append("Generated: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("Mode: \(mode.title) | DNS: \(dnsProvider.title)")
        lines.append("")
        for d in diagnostics {
            lines.append("[\(d.displayName) - \(d.interface)]")
            lines.append("  Public IP: \(d.publicIP ?? "unreachable")")
            lines.append("  Gateway: \(d.gateway ?? "none") (scoped: \(d.hasScopedRoute ? "yes" : "no"))")
            if let rtt = d.rttMs {
                let jit = d.jitterMs.map { String(format: " ±%.1f ms", $0) } ?? ""
                lines.append(String(format: "  Latency: %.1f ms%@ | Loss: %.0f%%", rtt, jit, d.packetLossPercent))
            } else {
                lines.append("  Latency: unreachable (Loss: 100%)")
            }
            lines.append("  Captive Portal: \(d.captivePortalDetected ? "YES" : "no")")
            lines.append("  DNS: \(d.dnsStatus)")
            lines.append("  Note: \(d.healthNote)")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func curlText(interface: String, url: String, maxTime: Int) -> String? {
        let result = ProcessRunner.run(
            "/usr/bin/curl",
            [
                "--interface", interface,
                "--connect-timeout", "3",
                "--max-time", String(maxTime),
                "-sL", url
            ],
            timeout: TimeInterval(maxTime + 3)
        )
        guard result.succeeded else { return nil }
        return result.output
    }
}
