import AppKit
import MergeKit
import SwiftUI

// MARK: - Permission Row

struct PermissionRow: View {
    @Environment(\.colorScheme) private var scheme
    var item: PermissionCenter.Item
    var action: () -> Void

    var body: some View {
        let color: Color = {
            switch item.status {
            case .ready: return Palette.mint
            case .needsAction: return Palette.amber
            case .optional: return Palette.accent
            case .unknown: return .secondary
            }
        }()
        let icon: String = {
            switch item.status {
            case .ready: return "checkmark"
            case .needsAction: return "exclamationmark"
            case .optional: return "circle.dashed"
            case .unknown: return "questionmark"
            }
        }()

        HStack(alignment: .top, spacing: 11) {
            ZStack {
                Circle().fill(color.opacity(0.14)).frame(width: 26, height: 26)
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.readable(color, scheme: scheme))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 12, weight: .semibold))
                Text(item.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            if let title = item.actionTitle {
                Button(title, action: action)
                    .buttonStyle(GlassButtonStyle(tint: item.status == .needsAction ? Palette.amber : Palette.accent))
            }
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Palette.cardFill(scheme)))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(color.opacity(item.status == .needsAction ? 0.28 : 0.10), lineWidth: 0.7)
        )
    }
}

// MARK: - Connections, Live Flows, Rules & Tethering Page

struct ConnectionsPage: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    @State private var subTab: SubTab = .rules
    @State private var newPattern = ""
    @State private var newAction: RuleAction = .primary

    enum SubTab: String, CaseIterable, Identifiable {
        case flows = "Live Flows"
        case rules = "Routing Rules"
        case tethering = "USB Tethering"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $subTab) {
                    ForEach(SubTab.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 360)
                Spacer()
                if subTab == .flows {
                    StatusPill(text: "\(state.activeFlows.count) active", color: Palette.accent, pulsing: !state.activeFlows.isEmpty)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider().overlay(Palette.cardBorder(scheme, opacity: 0.08))

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    switch subTab {
                    case .flows:
                        liveFlowsSection
                    case .rules:
                        rulesSection
                    case .tethering:
                        tetheringSection
                    }
                }
                .padding(20)
                .frame(maxWidth: 960)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var liveFlowsSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            CardHeader(
                title: "Live proxied flows",
                subtitle: "Every active SOCKS5 and HTTP connection routed through Netwich",
                icon: "arrow.left.arrow.right"
            ) {
                Button("Copy Proxy Env") { state.copyProxyCommand() }
                    .buttonStyle(GlassButtonStyle())
            }

            if state.activeFlows.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("No active flows right now")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Turn on system aggregation, start a download, or run curl with socks5h://127.0.0.1:\(String(state.localProxyPort)) to inspect live routing.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity)
                .padding(28)
            } else {
                ForEach(state.activeFlows) { flow in
                    HStack(spacing: 10) {
                        StatusPill(text: flow.proto, color: Palette.cyan, showsDot: false)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(flow.host):\(String(flow.port))")
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                            if let rule = flow.matchedRule {
                                Text("Rule: \(rule)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        StatusPill(text: flow.link, color: flow.link == "direct" ? .secondary : Palette.mint, showsDot: false)
                        Text("↓ \(ByteFormat.size(Int64(flow.rxBytes)))")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 78, alignment: .trailing)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Palette.cardFill(scheme)))
                }
            }
        }
        .padding(16)
        .glassSurface(cornerRadius: 18)
    }

    private var rulesSection: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: "One-click presets",
                    subtitle: "Keep banking/UPI logins and video calls stable while stacking downloads",
                    icon: "sparkles"
                )
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(RulePreset.allCases) { preset in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(preset.title).font(.system(size: 12, weight: .semibold))
                                Text(preset.subtitle)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 4)
                            Button("Add") { state.applyPreset(preset) }
                                .buttonStyle(GlassButtonStyle(tint: Palette.accent))
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.cardFill(scheme)))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.cardBorder(scheme, opacity: 0.08), lineWidth: 0.7))
                    }
                }
            }
            .padding(16)
            .glassSurface(cornerRadius: 18)

            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: "Custom domain rules",
                    subtitle: "Supports wildcards like *.hdfcbank.com or 192.168.*",
                    icon: "list.bullet.indent"
                )

                HStack(spacing: 8) {
                    TextField("*.example.com", text: $newPattern)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                    Picker("", selection: $newAction) {
                        ForEach(RuleAction.allCases) { action in
                            Text(action.title).tag(action)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                    Button("Add rule") {
                        let cleaned = newPattern.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleaned.isEmpty else { return }
                        state.addRule(DomainRule(pattern: cleaned, action: newAction))
                        newPattern = ""
                    }
                    .buttonStyle(GlassButtonStyle(tint: Palette.accent, isProminent: true))
                    .disabled(newPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                VStack(spacing: 6) {
                    ForEach(state.rules) { rule in
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(
                                get: { rule.isEnabled },
                                set: { _ in state.toggleRule(id: rule.id) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .tint(Palette.accent)

                            Text(rule.pattern)
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            if let note = rule.note {
                                Text(note).font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            StatusPill(
                                text: rule.pinnedInterface ?? rule.action.title,
                                color: rule.action == .block ? Palette.rose : (rule.action == .primary ? Palette.amber : (rule.action == .direct ? .secondary : Palette.accent)),
                                showsDot: false
                            )
                            Button {
                                state.deleteRule(id: rule.id)
                            } label: {
                                Image(systemName: "trash").font(.system(size: 10.5))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Palette.cardFill(scheme)))
                    }
                }
            }
            .padding(16)
            .glassSurface(cornerRadius: 18)
        }
    }

    private var tetheringSection: some View {
        let steps: [(String, String, String)] = [
            ("cable.connector", "Connect the phone", "Use a data-capable USB-C or Lightning cable. Charge-only cables will not appear as a network adapter."),
            ("iphone.gen3", "Turn on USB tethering", "Android: Settings > Network & internet > Hotspot & tethering > USB tethering. iPhone: Personal Hotspot and trust this Mac."),
            ("checkmark.shield", "Approve on the Mac", "Accept the trust prompt once. The adapter appears automatically as en5, en6, or feth0."),
            ("leaf.fill", "Set a daily data cap (optional)", "Open Settings > Data Caps to mark Jio/Airtel 5G hotspots as metered so Netwich protects your daily allowance.")
        ]
        return VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: "Add a second connection",
                    subtitle: "USB tethering is faster, cooler, and lower latency than Wi-Fi hotspot",
                    icon: "cable.connector"
                ) {
                    StatusPill(
                        text: state.enabledLinkCount > 1 ? "\(state.enabledLinkCount) links ready" : "1 link",
                        color: state.enabledLinkCount > 1 ? Palette.mint : Palette.amber
                    )
                }

                VStack(spacing: 7) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 11) {
                            ZStack {
                                Circle().fill(Palette.accent.opacity(0.14)).frame(width: 26, height: 26)
                                Image(systemName: step.0)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Palette.readable(Palette.accent, scheme: scheme))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(step.1).font(.system(size: 12, weight: .semibold))
                                Text(step.2).font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(index + 1)").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.cardFill(scheme)))
                    }
                }
            }
            .padding(16)
            .glassSurface(cornerRadius: 18)

            HStack(spacing: 10) {
                Image(systemName: "info.circle").foregroundStyle(Palette.readable(Palette.cyan, scheme: scheme))
                Text("Older Android phones using RNDIS need the HoRNDIS driver. Modern Android and iPhone devices use CDC-NCM with no driver required.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Driver notes") {
                    if let url = URL(string: "https://github.com/jwise/HoRNDIS") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(GlassButtonStyle())
            }
            .padding(14)
            .glassSurface(cornerRadius: 16, elevated: false)
        }
    }
}

// MARK: - Diagnostics Page

struct DiagnosticsPage: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Network health & ISP diagnostics")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Checks latency, jitter, packet loss, public IP, gateway, captive portals, and DNS health per adapter.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !state.diagnostics.isEmpty {
                        Button("Copy Report") { state.copyDiagnosticReport() }
                            .buttonStyle(GlassButtonStyle())
                    }
                    Button {
                        Task { await state.runDiagnostics() }
                    } label: {
                        if state.isRunningDiagnostics {
                            Label("Scanning...", systemImage: "hourglass")
                        } else {
                            Label("Run Diagnostics", systemImage: "stethoscope")
                        }
                    }
                    .buttonStyle(GlassButtonStyle(tint: Palette.accent, isProminent: true))
                    .disabled(state.isRunningDiagnostics)
                }
                .padding(16)
                .glassSurface(cornerRadius: 18)

                if state.diagnostics.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(Palette.readable(Palette.accent, scheme: scheme))
                        Text("Spot hidden dropouts before a call or download fails")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Useful when Wi-Fi looks connected but has no upstream, when Jio/Airtel DNS blocks a site, or to confirm two adapters use different public IPs.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(36)
                    .glassSurface(cornerRadius: 18, elevated: false)
                } else {
                    ForEach(state.diagnostics) { diag in
                        diagnosticCard(diag)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 940)
            .frame(maxWidth: .infinity)
        }
    }

    private func diagnosticCard(_ diag: AdapterDiagnostic) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("\(diag.displayName) (\(diag.interface))")
                    .font(.system(size: 13.5, weight: .semibold))
                StatusPill(
                    text: diag.captivePortalDetected ? "Captive Portal" : (diag.isHealthy ? "Healthy" : "Check Link"),
                    color: diag.captivePortalDetected ? Palette.amber : (diag.isHealthy ? Palette.mint : Palette.rose)
                )
                Spacer()
                Text(diag.publicIP ?? "No public IP")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 0) {
                miniStat("RTT", diag.rttMs.map { String(format: "%.1f ms", $0) } ?? "--")
                miniStat("Jitter", diag.jitterMs.map { String(format: "%.1f ms", $0) } ?? "--")
                miniStat("Loss", String(format: "%.0f%%", diag.packetLossPercent))
                miniStat("Gateway", diag.gateway ?? "none")
                miniStat("Scoped", diag.hasScopedRoute ? "Yes" : "No")
                miniStat("DNS", diag.dnsStatus)
            }

            Text(diag.healthNote)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .glassSurface(cornerRadius: 18)
    }

    private func miniStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).microLabel()
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Browser Extension Page

struct ExtensionPage: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    @State private var copiedBrowser: String?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                bridgeCard

                HStack(alignment: .top, spacing: 14) {
                    browserCard(
                        title: "Chrome, Brave, Edge, Arc",
                        icon: "globe",
                        tint: Palette.accent,
                        steps: [
                            "Open chrome://extensions (or brave://extensions).",
                            "Turn on Developer mode at top right.",
                            "Click Load unpacked.",
                            "Select the folder revealed by Netwich."
                        ],
                        folder: "chromium"
                    )

                    browserCard(
                        title: "Firefox",
                        icon: "flame",
                        tint: Palette.amber,
                        steps: [
                            "Open about:debugging#/runtime/this-firefox.",
                            "Click Load Temporary Add-on...",
                            "Pick manifest.json inside the firefox folder.",
                            "Use the signed ZIP for permanent installs."
                        ],
                        folder: "firefox"
                    )
                }

                VStack(alignment: .leading, spacing: 7) {
                    CardHeader(title: "Security & cross-platform note", icon: "lock.shield")
                    Text("The extension works on both macOS and Windows. It talks only to 127.0.0.1:19288-19290, and Netwich rejects any request from normal web origins with HTTP 403.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .glassSurface(cornerRadius: 18, elevated: false)
            }
            .padding(20)
            .frame(maxWidth: 960)
            .frame(maxWidth: .infinity)
        }
    }

    private var bridgeCard: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill((state.browserBridgePort != nil ? Palette.mint : Palette.rose).opacity(0.14))
                    .frame(width: 40, height: 40)
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.readable(state.browserBridgePort != nil ? Palette.mint : Palette.rose, scheme: scheme))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(state.browserBridgePort != nil ? "Extension bridge is listening" : "Extension bridge is offline")
                    .font(.system(size: 12.5, weight: .semibold))
                Text(state.browserBridgePort.map { "Extension-only loopback on 127.0.0.1:\(String($0)). Web pages are blocked with 403." }
                     ?? "Restart Netwich to restore the local bridge.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { state.setup.revealExtensions(browser: "chromium") } label: {
                Label("Reveal", systemImage: "folder")
            }
            .buttonStyle(GlassButtonStyle())
            if let port = state.browserBridgePort, let url = URL(string: "http://127.0.0.1:\(port)/ping") {
                Button { NSWorkspace.shared.open(url) } label: {
                    Label("Test", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(GlassButtonStyle(tint: Palette.accent))
            }
        }
        .padding(16)
        .glassSurface(cornerRadius: 18)
    }

    private func browserCard(title: String, icon: String, tint: Color, steps: [String], folder: String) -> some View {
        let fg = Palette.readable(tint, scheme: scheme)
        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(fg)
                Text(title).font(.system(size: 12.5, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(index + 1)")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(fg)
                            .frame(width: 17, height: 17)
                            .background(Circle().fill(tint.opacity(0.14)))
                        Text(step).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 7) {
                Button { state.setup.revealExtensions(browser: folder) } label: {
                    Label("Reveal", systemImage: "folder")
                }
                .buttonStyle(GlassButtonStyle())
                Button {
                    let path = PermissionCenter.extensionFolderURL(for: folder)?.path ?? "extension/\(folder)"
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                    copiedBrowser = folder
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        if copiedBrowser == folder { copiedBrowser = nil }
                    }
                } label: {
                    Label(copiedBrowser == folder ? "Copied" : "Copy path", systemImage: copiedBrowser == folder ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(GlassButtonStyle())
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 18)
    }
}

// MARK: - Tabbed Settings View

struct SettingsView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    @State private var sectionTab: SettingsTab = .general

    enum SettingsTab: String, CaseIterable, Identifiable {
        case general = "General"
        case network = "Network & DNS"
        case downloads = "Downloads"
        case dataCaps = "Data Caps"
        case setup = "Setup"
        case about = "About"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $sectionTab) {
                    ForEach(SettingsTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 560)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider().overlay(Palette.cardBorder(scheme, opacity: 0.08))

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    switch sectionTab {
                    case .general: generalSection
                    case .network: networkSection
                    case .downloads: downloadsSection
                    case .dataCaps: dataCapsSection
                    case .setup: setupSection
                    case .about: aboutSection
                    }
                }
                .padding(20)
                .frame(maxWidth: 740)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var generalSection: some View {
        card(title: "General", icon: "gearshape") {
            row(title: "Start at login", subtitle: "Launch Netwich automatically when you sign in") {
                Toggle("", isOn: Binding(get: { state.launchAtLogin }, set: { state.setLaunchAtLogin($0) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Palette.accent)
            }
            divider
            row(title: "Show live speed in menu bar", subtitle: "Displays throughput when aggregation or downloads are active") {
                Toggle("", isOn: $state.showSpeedInMenuBar)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Palette.accent)
            }
            divider
            row(title: "Desktop notifications", subtitle: "Alert on download completion, failures, and data cap thresholds") {
                Toggle("", isOn: $state.notificationsEnabled)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Palette.accent)
            }
        }
    }

    private var networkSection: some View {
        card(title: "Network, Proxy & DNS-over-HTTPS", icon: "network") {
            row(title: "Routing mode", subtitle: state.mode.detail) {
                Picker("", selection: $state.mode) {
                    ForEach(AggregationMode.allCases) { m in Text(m.title).tag(m) }
                }
                .labelsHidden().frame(width: 150)
            }
            divider
            row(title: "DNS resolver", subtitle: "DoH helps bypass ISP DNS throttling or blocking") {
                Picker("", selection: $state.dnsProvider) {
                    ForEach(DNSProvider.allCases) { p in Text(p.title).tag(p) }
                }
                .labelsHidden().frame(width: 210)
            }
            divider
            row(title: "Also configure HTTP/HTTPS system proxy", subtitle: "Route older CLI and desktop apps that ignore SOCKS5 (takes effect next toggle)") {
                Toggle("", isOn: $state.alsoSetHTTPProxy)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Palette.accent)
            }
            divider
            row(title: "Unified proxy port", subtitle: "SOCKS5 + HTTP CONNECT auto-detected on 127.0.0.1:\(String(state.localProxyPort))") {
                Button("Copy Export") { state.copyProxyCommand() }
                    .buttonStyle(GlassButtonStyle())
            }
            divider
            row(title: "Extension bridge", subtitle: state.browserBridgePort.map { "127.0.0.1:\(String($0))" } ?? "Offline") {
                StatusPill(text: state.browserBridgePort != nil ? "listening" : "offline", color: state.browserBridgePort != nil ? Palette.mint : .secondary)
            }
        }
    }

    private var downloadsSection: some View {
        card(title: "Downloads", icon: "arrow.down.circle") {
            row(title: "Save to", subtitle: state.defaultDestinationFolder.path) {
                Button("Choose...") { state.chooseDestinationFolder() }.buttonStyle(GlassButtonStyle())
            }
            divider
            row(title: "Auto-categorize subfolders", subtitle: "Sort into Installers, Archives, Videos, Documents, Code, etc.") {
                Toggle("", isOn: $state.autoCategorize)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Palette.accent)
            }
            divider
            row(title: "Streams per download", subtitle: "Dynamic chunks with automatic work stealing") {
                Stepper(value: $state.defaultConcurrency, in: 2...32, step: 2) {
                    Text("\(state.defaultConcurrency)").font(.system(size: 11.5, weight: .semibold, design: .monospaced)).frame(width: 24)
                }.fixedSize()
            }
            divider
            row(title: "Max simultaneous downloads", subtitle: "Extra files wait neatly in the queue") {
                Stepper(value: $state.maxConcurrentDownloads, in: 1...8, step: 1) {
                    Text("\(state.maxConcurrentDownloads)").font(.system(size: 11.5, weight: .semibold, design: .monospaced)).frame(width: 24)
                }.fixedSize()
            }
        }
    }

    private var dataCapsSection: some View {
        card(title: "Metered links & daily data caps", icon: "leaf.fill") {
            if state.linkRows.isEmpty {
                Text("Connect an adapter to configure its daily data cap.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            } else {
                ForEach(state.linkRows) { link in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("\(link.displayName) (\(link.name))").font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Text("Today: \(ByteFormat.size(Int64(link.todayBytes)))")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Toggle("Metered", isOn: Binding(
                                get: { link.isMetered },
                                set: { state.setCapConfig(link: link.name, isMetered: $0, dailyCapMB: link.dailyCapMB > 0 ? link.dailyCapMB : 1500) }
                            ))
                            .toggleStyle(.switch).controlSize(.mini)
                        }

                        if link.isMetered {
                            HStack {
                                Text("Daily limit").font(.system(size: 11)).foregroundStyle(.secondary)
                                Spacer()
                                ForEach([500, 1000, 1500, 2000, 5000], id: \.self) { mb in
                                    Button("\(mb >= 1000 ? "\(Double(mb)/1000.0 == floor(Double(mb)/1000.0) ? "\(mb/1000)" : String(format: "%.1f", Double(mb)/1000.0)) GB" : "\(mb) MB")") {
                                        state.setCapConfig(link: link.name, isMetered: true, dailyCapMB: mb)
                                    }
                                    .buttonStyle(GlassButtonStyle(tint: Palette.amber, isProminent: link.dailyCapMB == mb))
                                }
                            }
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Palette.cardFill(scheme)))
                }
                divider
                HStack {
                    Text("Warns at 80% and stops routing new traffic through the link at 100%.")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset Today's Usage") { state.resetTodayUsage() }
                        .buttonStyle(GlassButtonStyle())
                }
            }
        }
    }

    private var setupSection: some View {
        card(title: "Setup checks", icon: "checkmark.shield") {
            ForEach(state.setup.items) { item in
                PermissionRow(item: item) { state.setup.performAction(for: item) }
            }
            divider
            HStack {
                Text("No Accessibility, Screen Recording, Full Disk Access, or kernel extensions needed.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                Spacer()
                Button("Re-scan") { Task { await state.setup.refresh() } }
                    .buttonStyle(GlassButtonStyle())
            }
        }
    }

    private var aboutSection: some View {
        card(title: "About Netwich", icon: "info.circle") {
            row(title: "Netwich", subtitle: "Multi-link aggregation and dynamic downloader (MIT License)") {
                Text(BrowserBridgeServer.appVersion).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
            }
            divider
            row(title: "Cross-platform", subtitle: "Native SwiftUI on macOS; zero-dependency Rust core for Windows, macOS, and Linux") {
                Button("GitHub") {
                    if let url = URL(string: "https://github.com/ParthKhansali/Netwich") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(GlassButtonStyle())
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(Palette.cardBorder(scheme, opacity: 0.08)).frame(height: 1)
    }

    private func card<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Palette.readable(Palette.accent, scheme: scheme))
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            VStack(spacing: 9) { content() }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 18)
    }

    private func row<Trailing: View>(title: String, subtitle: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .medium))
                Text(subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Onboarding View

struct OnboardingView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    var onFinish: () -> Void
    @State private var step = 0
    private let lastStep = 3

    var body: some View {
        ZStack {
            AuroraBackdrop(isActive: true)
            VStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(26)
                    .id(step)
                    .transition(.opacity)
                footer
            }
            .glassSurface(cornerRadius: 24)
            .padding(18)
            .frame(width: 720, height: 560)
        }
        .task { await state.setup.refresh() }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case 0:
            VStack(spacing: 14) {
                Spacer()
                NetwichBrand.appIcon(size: 84).shadow(color: Palette.accent.opacity(0.35), radius: 22, y: 8)
                Text("Netwich").font(.system(size: 30, weight: .semibold, design: .rounded))
                Text("Stack your connections. Keep every transfer alive.").font(.system(size: 13)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 9) {
                    bullet("square.stack.3d.up.fill", "Combine Wi-Fi, Ethernet, and USB 5G tether locally.")
                    bullet("arrow.down.circle.fill", "Dynamic work-stealing downloads need zero admin password.")
                    bullet("pin.fill", "Pin banking, UPI, and video calls so sessions stay rock-solid.")
                    bullet("leaf.fill", "Protect daily mobile data caps with automatic warnings and cutoffs.")
                }
                .frame(width: 440, alignment: .leading)
                .padding(.top, 8)
                Spacer()
            }
        case 1:
            VStack(alignment: .leading, spacing: 12) {
                Text("Pick your default mode").font(.system(size: 20, weight: .semibold))
                Text("Switch anytime from the dashboard, menu bar, or browser extension.").font(.system(size: 11.5)).foregroundStyle(.secondary)
                ForEach(AggregationMode.allCases) { m in
                    Button {
                        state.mode = m
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: m.symbolName).foregroundStyle(Palette.readable(Palette.accent, scheme: scheme)).frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.title).font(.system(size: 12.5, weight: .semibold))
                                Text(m.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if state.mode == m {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.mint)
                            }
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12).fill(state.mode == m ? Palette.accent.opacity(0.12) : Palette.cardFill(scheme)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
        case 2:
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Setup checks").font(.system(size: 20, weight: .semibold))
                    Spacer()
                    Button("Re-scan") { Task { await state.setup.refresh() } }.buttonStyle(GlassButtonStyle())
                }
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        ForEach(state.setup.items) { item in
                            PermissionRow(item: item) { state.setup.performAction(for: item) }
                        }
                    }
                }
            }
        default:
            VStack(spacing: 14) {
                Spacer()
                ZStack {
                    Circle().fill(Palette.mint.opacity(0.16)).frame(width: 68, height: 68)
                    Image(systemName: "checkmark").font(.system(size: 28, weight: .bold)).foregroundStyle(Palette.readable(Palette.mint, scheme: scheme))
                }
                Text("You are ready").font(.system(size: 22, weight: .semibold))
                Text("Add a link immediately for multi-link downloads, or toggle System Proxy in the sidebar when you want apps routed across every link.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                Spacer()
            }
        }
    }

    private func bullet(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.readable(Palette.accent, scheme: scheme)).frame(width: 18)
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Skip") { onFinish() }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary).opacity(step == lastStep ? 0 : 1)
            Spacer()
            HStack(spacing: 5) {
                ForEach(0...lastStep, id: \.self) { index in
                    Capsule().fill(index == step ? Palette.accent : Palette.subtleTrack(scheme)).frame(width: index == step ? 16 : 5, height: 5).animation(Motion.morph, value: step)
                }
            }
            Spacer()
            if step > 0 {
                Button("Back") { withAnimation(Motion.morph) { step -= 1 } }.buttonStyle(GlassButtonStyle())
            }
            Button(step < lastStep ? "Continue" : "Open Netwich") {
                if step < lastStep { withAnimation(Motion.morph) { step += 1 } }
                else { onFinish() }
            }
            .buttonStyle(GlassButtonStyle(tint: step < lastStep ? Palette.accent : Palette.mint, isProminent: true))
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}

// MARK: - Menu Bar View

struct MenuBarView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                NetwichBrand.mark(size: 14, isDarkSurface: scheme == .dark)
                Text("Netwich").font(.system(size: 12.5, weight: .semibold))
                Spacer()
                StatusPill(
                    text: state.isOn ? state.mode.shortTitle : "idle",
                    color: state.isOn ? Palette.mint : .secondary,
                    pulsing: state.isOn
                )
            }

            HStack(spacing: 3) {
                ForEach(AggregationMode.allCases) { m in
                    Button {
                        state.mode = m
                    } label: {
                        Text(m.shortTitle)
                            .font(.system(size: 10, weight: state.mode == m ? .semibold : .regular))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(state.mode == m ? Palette.accent.opacity(0.22) : Color.clear))
                            .foregroundStyle(state.mode == m ? Palette.readable(Palette.accent, scheme: scheme) : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.cardFill(scheme)))

            VStack(spacing: 8) {
                HStack(alignment: .lastTextBaseline) {
                    Text(ByteFormat.rate(state.currentDownloadSpeedBytesPerSec))
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Spacer()
                    Text("\(state.enabledLinkCount) links")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Sparkline(values: state.speedHistory, secondary: state.uploadHistory, tint: Palette.accent, secondaryTint: Palette.mint, lineWidth: 1.4)
                    .frame(height: 36)

                ForEach(state.linkRows.prefix(4)) { link in
                    HStack(spacing: 6) {
                        Image(systemName: link.kind.symbolName)
                            .font(.system(size: 9.5))
                            .foregroundStyle(link.enabled ? Palette.readable(Palette.forKind(link.kind), scheme: scheme) : Color.secondary)
                            .frame(width: 13)
                        Text(link.displayName).font(.system(size: 10.5, weight: .medium))
                        Text(ByteFormat.rtt(link.rttMs))
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(link.enabled ? ByteFormat.rate(link.downBytesPerSecond) : "off")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 11).fill(Palette.cardFill(scheme)))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Palette.cardBorder(scheme, opacity: 0.08), lineWidth: 0.7))

            Button {
                Task { await state.setOn(!state.isOn) }
            } label: {
                Label(
                    state.isOn ? "Pause system proxy" : "Enable system proxy",
                    systemImage: state.isOn ? "pause.fill" : "bolt.horizontal.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(GlassButtonStyle(tint: state.isOn ? Palette.amber : Palette.accent, isProminent: true))
            .disabled(state.phase == .activating)

            HStack {
                Button("Dashboard") { state.activateWindow() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Palette.readable(Palette.accent, scheme: scheme))
                Spacer()
                Button("Copy Proxy") { state.copyProxyCommand() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Quit") {
                    state.cleanupOnQuit()
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 300)
        .background(.ultraThinMaterial)
    }
}
