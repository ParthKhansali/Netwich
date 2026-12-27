import AppKit
import MergeKit
import SwiftUI

// MARK: - Permission Row

struct PermissionRow: View {
    var item: PermissionCenter.Item
    var action: () -> Void

    var body: some View {
        let color: Color = {
            switch item.status {
            case .ready: return Palette.mint
            case .needsAction: return Palette.amber
            case .optional: return .white
            case .unknown: return Theme.secondaryText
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

        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(color.opacity(0.14)).frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(color)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text(item.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            if let title = item.actionTitle {
                CapsuleButton(title: title, prominent: item.status == .needsAction, action: action)
            }
        }
        .padding(.vertical, 6)
    }
}

// MARK: - Connections, Rules, Flows & USB Tethering Page

struct ConnectionsPage: View {
    @Environment(\.showsSidebar) private var showsSidebar
    @Bindable var state: AppState
    @Binding var subTab: SubTab
    @State private var newPattern = ""
    @State private var newAction: RuleAction = .primary

    enum SubTab: String, CaseIterable, Identifiable {
        case adapters = "Adapters"
        case rules = "Routing Rules"
        case flows = "Live Flows"
        case tethering = "USB Tethering"
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 22) {
                PageTitle(
                    title: "Connections",
                    subtitle: "Manage adapter roles, daily caps, sticky domain rules, and USB tethering."
                )
                .padding(.top, showsSidebar ? 28 : TrafficLights.clearance + 16)

                HStack(spacing: 8) {
                    ForEach(SubTab.allCases) { item in
                        CapsuleButton(title: item.rawValue, isSelected: subTab == item) {
                            withAnimation(Motion.snappy) { subTab = item }
                        }
                    }
                    Spacer()
                    if subTab == .flows {
                        StatusPill(text: "\(state.activeFlows.count) active", color: Palette.mint, pulsing: !state.activeFlows.isEmpty)
                    }
                }

                switch subTab {
                case .adapters:
                    adaptersSection
                case .rules:
                    rulesSection
                case .flows:
                    liveFlowsSection
                case .tethering:
                    tetheringSection
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, Theme.bottomRoom)
        }
        .scrollIndicators(.never)
        .background(Theme.background)
    }

    private var adaptersSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if state.linkRows.isEmpty {
                Text("No active adapters detected. Connect Wi-Fi, Ethernet, or plug in a phone over USB.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.vertical, 20)
            } else {
                VStack(spacing: 4) {
                    ForEach(state.linkRows) { link in
                        AdapterRow(state: state, link: link)
                    }
                }
                .padding(6)
                .darkPanel(cornerRadius: 16)

                if state.linkRows.count < 2 {
                    HStack(spacing: 12) {
                        Image(systemName: "cable.connector")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Theme.secondaryText)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Want faster combined downloads?")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("Plug in a phone over USB-C and turn on USB Tethering to add a second uplink.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.secondaryText)
                        }
                        Spacer()
                        CapsuleButton(title: "Open USB Guide") {
                            withAnimation(Motion.snappy) { subTab = .tethering }
                        }
                    }
                    .padding(16)
                    .darkPanel(cornerRadius: 14, strokeOpacity: 0.10)
                }

                DataUsageCard(state: state, compact: true)
            }
        }
    }

    private var liveFlowsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardHeader(
                title: "Live proxied flows",
                subtitle: "Every active SOCKS5 and HTTP connection routed through 127.0.0.1:\(String(state.localProxyPort))"
            ) {
                CapsuleButton(title: "Copy Proxy Env", leadingImage: "terminal") {
                    state.copyProxyCommand()
                }
            }

            if state.activeFlows.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(Theme.tertiaryText)
                    Text("No active flows right now")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Turn on system aggregation, start a download, or run curl with socks5h://127.0.0.1:\(String(state.localProxyPort)).")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity)
                .padding(32)
                .darkPanel()
            } else {
                VStack(spacing: 2) {
                    ForEach(state.activeFlows) { flow in
                        FlowRowCompact(flow: flow)
                    }
                }
            }
        }
    }

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "One-click presets")
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(RulePreset.allCases) { preset in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(preset.title)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text(preset.subtitle)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.secondaryText)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 4)
                            CapsuleButton(title: "Add") { state.applyPreset(preset) }
                        }
                        .padding(14)
                        .darkPanel(cornerRadius: 14)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Custom domain rules")

                HStack(spacing: 8) {
                    TextField(
                        "",
                        text: $newPattern,
                        prompt: Text(verbatim: "*.hdfcbank.com or 192.168.*").foregroundStyle(Theme.tertiaryText)
                    )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Capsule().fill(Color.white.opacity(0.08)))

                    Picker("", selection: $newAction) {
                        ForEach(RuleAction.allCases) { action in
                            Text(action.title).tag(action)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)

                    CapsuleButton(title: "Add rule", prominent: true) {
                        let cleaned = newPattern.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleaned.isEmpty else { return }
                        state.addRule(DomainRule(pattern: cleaned, action: newAction))
                        newPattern = ""
                    }
                    .disabled(newPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                VStack(spacing: 2) {
                    ForEach(state.rules) { rule in
                        RuleRowMochy(rule: rule) {
                            state.toggleRule(id: rule.id)
                        } onDelete: {
                            state.deleteRule(id: rule.id)
                        }
                    }
                }
            }
        }
    }

    private var tetheringSection: some View {
        let steps: [(String, String, String)] = [
            ("cable.connector", "Plug in a data cable", "Use a data-capable USB-C or Lightning cable. Charge-only cables never trigger USB detection."),
            ("iphone.gen3", "Toggle USB tethering once on the phone", "Android: Settings > Network & internet > Hotspot & tethering > USB tethering. iPhone: Personal Hotspot + trust this Mac."),
            ("bolt.horizontal.circle", "Netwich connects automatically", "macOS kernel IOKit fires once when the phone attaches. TetherKit starts, requests DHCP, and sets a scoped route with 0% idle polling."),
            ("leaf.fill", "Set a daily data cap (optional)", "Open Settings > Data Caps to mark Jio/Airtel 5G hotspots as metered so Netwich protects your daily allowance.")
        ]
        return VStack(alignment: .leading, spacing: 14) {
            autoTetherControlCard

            VStack(spacing: 8) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 14) {
                        Text("\(index + 1)")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(.black)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(.white))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(step.1)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.white)
                            Text(step.2)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.secondaryText)
                        }
                        Spacer()
                        Image(systemName: step.0)
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                    .padding(14)
                    .darkPanel(cornerRadius: 14)
                }
            }

            HStack(spacing: 12) {
                Text("iPhone USB works natively via macOS with no driver. Android RNDIS uses TetherKit automatically when installed. On Windows, netwich-core watches for RNDIS adapters automatically.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                CapsuleButton(title: "Driver notes", systemImage: "arrow.up.right") {
                    if let url = URL(string: "https://github.com/ParthKhansali/Netwich#usb-tethering") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private var autoTetherControlCard: some View {
        let dotColor: Color = {
            switch state.tetherState {
            case .connected: return Palette.mint
            case .watching: return Palette.accent
            case .detecting, .connecting: return Palette.cyan
            case .needsPermission, .error: return Palette.amber
            case .disabled, .unavailable: return Theme.tertiaryText
            }
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(dotColor.opacity(0.16))
                        .frame(width: 38, height: 38)
                    if state.tetherState.isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "cable.connector")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(dotColor)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Android USB Auto-Tether")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(.white)
                        StatusPill(
                            text: state.tetherState.shortLabel,
                            color: dotColor,
                            pulsing: state.tetherState.isConnected || state.tetherState.isBusy
                        )
                    }
                    Text(autoTetherDetail)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                }

                Spacer(minLength: 8)

                if case .connected = state.tetherState {
                    CapsuleButton(title: "Disconnect") {
                        state.disconnectUSBTether()
                    }
                } else {
                    CapsuleButton(
                        title: state.tetherState.isBusy ? "Working..." : "Connect Now",
                        prominent: true
                    ) {
                        state.connectUSBTether()
                    }
                    .disabled(state.tetherState.isBusy)
                }

                Toggle("Auto", isOn: $state.autoTetherEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Automatically detect and tether Android phones on USB plug-in (0% idle polling)")
            }

            if case .needsPermission(let line) = state.tetherState {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ONE-TIME SUDOERS RULE (NO PASSWORD PROMPTS)")
                        .microLabel(Palette.amber)
                    HStack(spacing: 8) {
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.90))
                            .lineLimit(2)
                            .textSelection(.enabled)
                        Spacer()
                        CapsuleButton(title: "Copy Rule", leadingImage: "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(line, forType: .string)
                            state.showToast("Copied sudoers rule")
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.45)))
                }
            }
        }
        .padding(18)
        .darkPanel(cornerRadius: 16, strokeOpacity: 0.12)
    }

    private var autoTetherDetail: String {
        switch state.tetherState {
        case .watching:
            return "Kernel IOKit USB hotplug watcher is armed. Zero timers and zero CPU polling while unplugged."
        case .detecting:
            return "USB attach event received. Checking for an Android RNDIS device."
        case .connecting(let detail):
            return detail
        case .connected(let iface, let ip, let router, let managed):
            return "\(iface) active at \(ip) (gateway \(router))\(managed ? " · managed by Netwich" : " · adopted existing session")."
        case .needsPermission:
            return "TetherKit is installed, but passwordless sudo is not configured for background activation."
        case .error(let message):
            return message
        case .disabled:
            return "Auto-connect is paused. Toggle on to watch USB plug-in events with zero idle overhead."
        case .unavailable(let reason):
            return reason
        }
    }
}

private struct AdapterRow: View {
    @Bindable var state: AppState
    let link: LinkRow
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 14) {
            LinkIconBadge(kind: link.kind, isEnabled: link.enabled, isLive: link.isLive, size: 40)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(link.displayName)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(link.name.uppercased())
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.tertiaryText)
                    StatusPill(text: link.healthLabel, color: link.isCapped ? Palette.rose : (link.isLive ? Palette.mint : Theme.secondaryText))
                }
                Text("\(ByteFormat.rate(link.downBytesPerSecond)) · RTT \(ByteFormat.rtt(link.rttMs)) · Today \(ByteFormat.size(Int64(link.todayBytes)))")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
            }

            Spacer()

            Menu {
                ForEach(LinkRole.allCases) { r in
                    Button { state.setRole(link.id, r) } label: {
                        if link.role == r { Label("\(r.title) - \(r.summary)", systemImage: "checkmark") }
                        else { Text("\(r.title) - \(r.summary)") }
                    }
                }
            } label: {
                Text(link.role.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(Color.white.opacity(0.10)))

            Toggle("", isOn: Binding(get: { link.enabled }, set: { state.setLink(link.id, enabled: $0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isHovered ? Theme.hover : .clear))
        .onHover { isHovered = $0 }
    }
}

private struct RuleRowMochy: View {
    let rule: DomainRule
    let onToggle: () -> Void
    let onDelete: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { rule.isEnabled }, set: { _ in onToggle() }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)

            Text(rule.pattern)
                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)

            if let note = rule.note {
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
            }

            Spacer()

            StatusPill(
                text: rule.pinnedInterface ?? rule.action.title,
                color: rule.action == .block ? Palette.rose : (rule.action == .primary ? Palette.amber : (rule.action == .direct ? Theme.secondaryText : Palette.mint)),
                showsDot: false
            )

            Button(action: onDelete) {
                Image(systemName: "trash").font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.secondaryText)
            .opacity(isHovered ? 1 : 0.35)
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isHovered ? Theme.hover : .clear))
        .onHover { isHovered = $0 }
    }
}

// MARK: - Diagnostics Page

struct DiagnosticsPage: View {
    @Environment(\.showsSidebar) private var showsSidebar
    @Bindable var state: AppState

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .bottom, spacing: 14) {
                    PageTitle(
                        title: "Diagnostics",
                        subtitle: "Latency, jitter, packet loss, public IP, gateway, captive portals, and DNS health."
                    )

                    HStack(spacing: 8) {
                        if !state.diagnostics.isEmpty {
                            CapsuleButton(title: "Copy Report", leadingImage: "doc.on.doc") {
                                state.copyDiagnosticReport()
                            }
                        }
                        CapsuleButton(
                            title: state.isRunningDiagnostics ? "Scanning..." : "Run Diagnostics",
                            leadingImage: state.isRunningDiagnostics ? "hourglass" : "stethoscope",
                            prominent: true
                        ) {
                            Task { await state.runDiagnostics() }
                        }
                        .disabled(state.isRunningDiagnostics)
                    }
                }
                .padding(.top, showsSidebar ? 26 : TrafficLights.clearance + 14)

                if state.diagnostics.isEmpty {
                    VStack(spacing: 18) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(Theme.tertiaryText)
                        VStack(spacing: 6) {
                            Text("Spot hidden dropouts before a call or download fails")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                            Text("Useful when Wi-Fi looks connected with no upstream, when ISP DNS blocks a site, or to confirm two adapters carry distinct public IPs.")
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.secondaryText)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 480)
                        }

                        HStack(spacing: 12) {
                            checkPreview("timer", "Latency & Jitter", "Measures RTT stability and packet loss per adapter.")
                            checkPreview("network", "IP & Gateway", "Verifies distinct public IPs and scoped routes.")
                            checkPreview("lock.shield", "DNS & Portals", "Detects ISP blocks and hotel/campus captive pages.")
                        }
                        .padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(36)
                    .darkPanel(cornerRadius: 18)
                } else {
                    VStack(spacing: 12) {
                        ForEach(state.diagnostics) { diag in
                            diagnosticCard(diag)
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, Theme.bottomRoom)
        }
        .scrollIndicators(.never)
        .background(Theme.background)
    }

    private func checkPreview(_ icon: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
    }

    private func diagnosticCard(_ diag: AdapterDiagnostic) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("\(diag.displayName) (\(diag.interface))")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                StatusPill(
                    text: diag.captivePortalDetected ? "Captive Portal" : (diag.isHealthy ? "Healthy" : "Check Link"),
                    color: diag.captivePortalDetected ? Palette.amber : (diag.isHealthy ? Palette.mint : Palette.rose)
                )
                Spacer()
                Text(diag.publicIP ?? "No public IP")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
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
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(18)
        .darkPanel(cornerRadius: 16)
    }

    private func miniStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased()).microLabel()
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Browser Extension Page

struct ExtensionPage: View {
    @Environment(\.showsSidebar) private var showsSidebar
    @Bindable var state: AppState
    var embedded: Bool = false
    @State private var copiedBrowser: String?
    @State private var installedBrowsers: [DetectedBrowser] = []
    @State private var installSheetBrowser: DetectedBrowser?
    @State private var bridgeCheckMessage: String?
    @State private var bridgeCheckOK: Bool?
    @State private var isCheckingBridge = false
    @State private var didRescan = false

    var body: some View {
        Group {
            if embedded {
                content
            } else {
                ScrollView(.vertical) {
                    content
                        .padding(.horizontal, Theme.gutter)
                        .padding(.bottom, Theme.bottomRoom)
                }
                .scrollIndicators(.never)
                .background(Theme.background)
            }
        }
        .onAppear {
            installedBrowsers = PermissionCenter.detectInstalledBrowsers()
        }
        .sheet(item: $installSheetBrowser) { browser in
            BrowserInstallSheet(state: state, browser: browser)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !embedded {
                PageTitle(
                    title: "Browser",
                    subtitle: "Optional for automatic browser download interception. System proxy and pasted links work without it."
                )
                .padding(.top, showsSidebar ? 26 : TrafficLights.clearance + 14)
            }

                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill((state.browserBridgePort != nil ? Palette.mint : Palette.rose).opacity(0.16))
                                .frame(width: 40, height: 40)
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(state.browserBridgePort != nil ? Palette.mint : Palette.rose)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(state.browserBridgePort != nil ? "Extension bridge is listening" : "Extension bridge is offline")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                                if state.isExtensionConnected {
                                    StatusPill(text: "Extension Connected", color: Palette.mint, pulsing: false)
                                }
                            }
                            Text(state.browserBridgePort.map { "Extension-only loopback on 127.0.0.1:\(String($0)). Web pages are blocked with HTTP 403." }
                                 ?? "Restart Netwich to restore the local bridge.")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.secondaryText)
                        }
                        Spacer()
                        CapsuleButton(title: "Reveal", leadingImage: "folder") {
                            state.setup.revealExtensions(browser: "chromium")
                        }
                        if state.browserBridgePort != nil {
                            CapsuleButton(
                                title: isCheckingBridge ? "Checking..." : "Check",
                                leadingImage: "checkmark.shield",
                                prominent: true
                            ) {
                                Task { await checkBridgeHealth() }
                            }
                        }
                    }

                    if let bridgeCheckMessage {
                        let statusColor: Color = bridgeCheckOK == true
                            ? (state.isExtensionConnected ? Palette.mint : Palette.amber)
                            : Palette.rose
                        HStack(spacing: 8) {
                            Circle().fill(statusColor).frame(width: 7, height: 7)
                            Text(bridgeCheckMessage)
                                .font(.system(size: 11.5))
                                .foregroundStyle(statusColor)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(statusColor.opacity(0.10)))
                    }
                }
                .padding(18)
                .darkPanel(cornerRadius: 16)

                // Detected browsers on this Mac
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        let connectedCount = installedBrowsers.filter {
                            state.isBrowserExtensionConnected(id: $0.id, family: $0.family)
                        }.count
                        SectionHeader(title: "Detected on this Mac")
                        Text(connectedCount > 0 ? "\(installedBrowsers.count) compatible · \(connectedCount) connected" : "\(installedBrowsers.count) compatible")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(connectedCount > 0 ? Palette.mint : Theme.tertiaryText)
                        Spacer()
                        CapsuleButton(
                            title: didRescan ? "Checked" : "Re-scan",
                            leadingImage: didRescan ? "checkmark" : "arrow.clockwise"
                        ) {
                            installedBrowsers = PermissionCenter.detectInstalledBrowsers()
                            didRescan = true
                            Task {
                                await checkBridgeHealth()
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                didRescan = false
                            }
                        }
                    }

                    if installedBrowsers.isEmpty {
                        Text("No compatible Chromium or Firefox browser found in Applications.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.secondaryText)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .darkPanel(cornerRadius: 14)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(installedBrowsers) { browser in
                                let isConnected = state.isBrowserExtensionConnected(id: browser.id, family: browser.family)
                                HStack(spacing: 12) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: browser.appURL.path))
                                        .resizable()
                                        .frame(width: 30, height: 30)

                                    VStack(alignment: .leading, spacing: 1.5) {
                                        HStack(spacing: 8) {
                                            Text(browser.name)
                                                .font(.system(size: 13.5, weight: .semibold))
                                                .foregroundStyle(.white)
                                            if isConnected {
                                                StatusPill(text: "Connected", color: Palette.mint, pulsing: false)
                                            }
                                        }
                                        Text(isConnected ? "Extension active and talking to Netwich." : browser.extensionsURLString)
                                            .font(.system(size: 11, design: isConnected ? .default : .monospaced))
                                            .foregroundStyle(isConnected ? Palette.mint.opacity(0.9) : Theme.secondaryText)
                                    }

                                    Spacer()

                                    if isConnected {
                                        CapsuleButton(title: "Manage", leadingImage: "arrow.up.right") {
                                            startGuidedInstall(for: browser)
                                        }
                                    } else {
                                        CapsuleButton(title: "Add to \(browser.name.replacingOccurrences(of: " Browser", with: ""))", leadingImage: "plus", prominent: true) {
                                            startGuidedInstall(for: browser)
                                        }
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .darkPanel(cornerRadius: 14)
                            }
                        }
                    }

                    if PermissionCenter.hasSafariInstalled() {
                        HStack(spacing: 12) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: "/Applications/Safari.app"))
                                .resizable()
                                .frame(width: 30, height: 30)

                            VStack(alignment: .leading, spacing: 1.5) {
                                Text("Safari")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text("No extension needed. Routes automatically when stacking is on, or drag/paste links into Netwich.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.secondaryText)
                            }

                            Spacer()

                            StatusPill(text: "System Proxy", color: .secondary, showsDot: false)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .darkPanel(cornerRadius: 14, strokeOpacity: 0.06)
                    }
                }

                HStack(alignment: .top, spacing: 14) {
                    browserCard(
                        title: "Chrome, Brave, Edge, Arc",
                        icon: "globe",
                        steps: [
                            "Open chrome://extensions (or brave://extensions).",
                            "Turn on Developer mode at top right.",
                            "Click Load unpacked.",
                            "Press Cmd+Shift+G, paste the copied path, press Return."
                        ],
                        folder: "chromium"
                    )

                    browserCard(
                        title: "Firefox & Zen",
                        icon: "flame",
                        steps: [
                            "Open about:debugging#/runtime/this-firefox.",
                            "Click Load Temporary Add-on...",
                            "Pick manifest.json inside the revealed firefox folder.",
                            "Use the signed ZIP for permanent installs."
                        ],
                        folder: "firefox"
                    )
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Security & cross-platform")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Browsers block apps from silently injecting unpacked extensions for security. Clicking Add asks macOS once for Automation access (optional) to open the extensions tab directly and copies the folder path. If declined, it opens a local guide tab inside that browser (HTTP 403 for normal websites). Talks only to 127.0.0.1:19288-19290.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .darkPanel(cornerRadius: 16)
        }
    }

    private func startGuidedInstall(for browser: DetectedBrowser) {
        if let path = PermissionCenter.extensionFolderURL(for: browser.family)?.path {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        }
        installSheetBrowser = browser
    }

    private func checkBridgeHealth() async {
        guard let port = state.browserBridgePort,
              let url = URL(string: "http://127.0.0.1:\(String(port))/ping") else {
            bridgeCheckOK = false
            bridgeCheckMessage = "Local bridge is offline. Restart Netwich to restore it."
            return
        }
        isCheckingBridge = true
        defer { isCheckingBridge = false }
        var req = URLRequest(url: url, timeoutInterval: 2)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (obj["app"] as? String) == "netwich" else {
                bridgeCheckOK = false
                bridgeCheckMessage = "Port \(port) replied unexpectedly (HTTP \(code))."
                return
            }
            bridgeCheckOK = true
            let version = (obj["version"] as? String) ?? BrowserBridgeServer.appVersion
            if state.isExtensionConnected {
                let connectedNames = installedBrowsers
                    .filter { state.isBrowserExtensionConnected(id: $0.id, family: $0.family) }
                    .map(\.name)
                if connectedNames.isEmpty {
                    bridgeCheckMessage = "All good. Bridge v\(version) on port \(port) is connected to your browser extension."
                } else {
                    bridgeCheckMessage = "All good. Bridge v\(version) on port \(port) is connected to \(connectedNames.joined(separator: ", "))."
                }
            } else {
                bridgeCheckMessage = "Bridge v\(version) is healthy on port \(port), waiting for your browser extension. Reload Netwich on the Extensions page or click its toolbar icon once."
            }
        } catch {
            bridgeCheckOK = false
            bridgeCheckMessage = "Could not reach Netwich bridge on port \(port). Restart Netwich."
        }
    }

    private func browserCard(title: String, icon: String, steps: [String], folder: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 9) {
                        Text("\(index + 1)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(.white))
                        Text(step).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                CapsuleButton(title: "Reveal", leadingImage: "folder") {
                    state.setup.revealExtensions(browser: folder)
                }
                CapsuleButton(
                    title: copiedBrowser == folder ? "Copied" : "Copy path",
                    leadingImage: copiedBrowser == folder ? "checkmark" : "doc.on.doc"
                ) {
                    let path = PermissionCenter.extensionFolderURL(for: folder)?.path ?? "extension/\(folder)"
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                    copiedBrowser = folder
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        if copiedBrowser == folder { copiedBrowser = nil }
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .darkPanel(cornerRadius: 16)
    }
}

private struct BrowserInstallSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var state: AppState
    let browser: DetectedBrowser
    @State private var copiedURL = false
    @State private var copiedPath = true
    @State private var launchState: LaunchState = .opening
    @State private var didOpenFallbackGuide = false

    private enum LaunchState: Equatable {
        case opening
        case openedDirectly
        case denied
        case fallbackOpened
    }

    private var extensionPath: String {
        PermissionCenter.extensionFolderURL(for: browser.family)?.path ?? "extension/\(browser.family)"
    }

    private var subtitleText: String {
        switch launchState {
        case .opening:
            return browser.family == "chromium"
                ? "Opening \(browser.extensionsURLString)... (Allow macOS Automation prompt once if asked)"
                : "Opening local setup tab in \(browser.name)..."
        case .openedDirectly:
            return "Opened \(browser.extensionsURLString) directly. Extension folder path is copied."
        case .denied:
            return "Automation was declined. Opened guide tab and copied \(browser.extensionsURLString)."
        case .fallbackOpened:
            return "Opened setup guide in \(browser.name) with \(browser.extensionsURLString) copied."
        }
    }

    private var subtitleColor: Color {
        switch launchState {
        case .openedDirectly: return Palette.mint
        case .denied: return Palette.amber
        case .opening, .fallbackOpened: return Theme.secondaryText
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: browser.appURL.path))
                    .resizable()
                    .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add Netwich to \(browser.name)")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                    Text(subtitleText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(subtitleColor)
                }
                Spacer()
                BarButton(systemImage: "xmark", size: 28, iconSize: 11) { dismiss() }
            }

            VStack(alignment: .leading, spacing: 10) {
                stepRow(
                    number: 1,
                    title: launchState == .openedDirectly ? "Extensions tab opened" : "Open \(browser.extensionsURLString) in a new tab",
                    detail: launchState == .openedDirectly
                        ? "\(browser.extensionsURLString) is ready in \(browser.name)."
                        : "Click Open to jump straight there, or press Cmd+T, Cmd+V, Return."
                ) {
                    HStack(spacing: 6) {
                        if browser.family == "chromium" {
                            CapsuleButton(
                                title: launchState == .openedDirectly ? "Open Again" : "Open Tab",
                                leadingImage: "arrow.up.right",
                                prominent: launchState != .openedDirectly
                            ) {
                                Task { await attemptDirectOpen() }
                            }
                        }
                        if launchState != .openedDirectly {
                            CapsuleButton(title: copiedURL ? "Copied" : "Copy URL", leadingImage: copiedURL ? "checkmark" : "doc.on.doc") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(browser.extensionsURLString, forType: .string)
                                copiedURL = true
                            }
                        }
                    }
                }

                stepRow(
                    number: 2,
                    title: browser.family == "firefox" ? "Click Load Temporary Add-on..." : "Turn on Developer mode, then click Load unpacked",
                    detail: browser.family == "firefox"
                        ? "Pick manifest.json inside the firefox folder."
                        : "Toggle Developer mode at the top right, then click Load unpacked (top left)."
                ) { EmptyView() }

                stepRow(
                    number: 3,
                    title: "Paste the extension path",
                    detail: "Folder path is ready on your clipboard. Press Cmd+Shift+G, Cmd+V, Return (or drag from Finder)."
                ) {
                    CapsuleButton(title: copiedPath ? "Copied" : "Copy Path", leadingImage: copiedPath ? "checkmark" : "doc.on.doc", prominent: launchState == .openedDirectly && !copiedPath) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(extensionPath, forType: .string)
                        copiedPath = true
                    }
                }
            }

            HStack {
                if state.isExtensionConnected {
                    StatusPill(text: "Extension Connected", color: Palette.mint, pulsing: false)
                } else if launchState == .denied {
                    Button("Automation Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.accent)
                } else {
                    Text("Browsers require one manual click for local unpacked extensions.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiaryText)
                }
                Spacer()
                CapsuleButton(title: "Reveal Folder", leadingImage: "folder") {
                    state.setup.revealExtensions(browser: browser.family)
                }
                CapsuleButton(title: "Done", prominent: true) { dismiss() }
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(Theme.panel)
        .preferredColorScheme(.dark)
        .task {
            await attemptDirectOpen()
        }
    }

    private func attemptDirectOpen() async {
        launchState = .opening
        let target = browser
        let result = await Task.detached(priority: .userInitiated) {
            PermissionCenter.openExtensionsTab(for: target)
        }.value

        switch result {
        case .openedDirectly:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(extensionPath, forType: .string)
            copiedPath = true
            launchState = .openedDirectly
        case .permissionDenied:
            openFallbackGuideOnce()
            launchState = .denied
        case .unavailable, .failed:
            openFallbackGuideOnce()
            launchState = .fallbackOpened
        }
    }

    private func openFallbackGuideOnce() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(browser.extensionsURLString, forType: .string)
        copiedURL = true
        copiedPath = false
        guard !didOpenFallbackGuide else { return }
        didOpenFallbackGuide = true

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if let port = state.browserBridgePort,
           let guideURL = URL(string: "http://127.0.0.1:\(String(port))/install?browser=\(browser.id)") {
            NSWorkspace.shared.open([guideURL], withApplicationAt: browser.appURL, configuration: config)
        } else {
            NSWorkspace.shared.openApplication(at: browser.appURL, configuration: config)
        }
    }

    private func stepRow<Action: View>(number: Int, title: String, detail: String, @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.black)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.white))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 6)
            action()
        }
        .padding(12)
        .darkPanel(cornerRadius: 12)
    }
}

// MARK: - Settings View

struct SettingsView: View {
    @Environment(\.showsSidebar) private var showsSidebar
    @Bindable var state: AppState
    @AppStorage("animatedBackgrounds") private var animatedBackgrounds = true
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
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 22) {
                PageTitle(
                    title: "Settings",
                    subtitle: "Look, DNS-over-HTTPS, downloads, metered caps, and setup checks."
                )
                .padding(.top, showsSidebar ? 26 : TrafficLights.clearance + 14)

                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(SettingsTab.allCases) { tab in
                            CapsuleButton(title: tab.rawValue, isSelected: sectionTab == tab) {
                                withAnimation(Motion.snappy) { sectionTab = tab }
                            }
                        }
                    }
                }
                .scrollIndicators(.never)

                switch sectionTab {
                case .general: generalSection
                case .network: networkSection
                case .downloads: downloadsSection
                case .dataCaps: dataCapsSection
                case .setup: setupSection
                case .about: aboutSection
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, Theme.bottomRoom)
        }
        .scrollIndicators(.never)
        .background(Theme.background)
    }

    private var generalSection: some View {
        panel(title: "General & Appearance") {
            row(title: "Moving backgrounds", subtitle: "Subtle atmospheric gradient motion behind the Overview header. Turn off to keep the backdrop still.") {
                Toggle("", isOn: $animatedBackgrounds)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            divider
            row(title: "Start at login", subtitle: "Launch Netwich automatically when you sign in") {
                Toggle("", isOn: Binding(get: { state.launchAtLogin }, set: { state.setLaunchAtLogin($0) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            divider
            row(title: "Keep running when window closes", subtitle: "Closing the window removes Netwich from the Dock while keeping it alive in the top menu bar (USB Auto-Tether, proxy, and downloads stay active). Use Cmd+Q or Quit in the menu bar to exit.") {
                Toggle("", isOn: $state.keepRunningOnClose)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            divider
            row(title: "Show live speed in menu bar", subtitle: "Displays throughput when aggregation or downloads are active") {
                Toggle("", isOn: $state.showSpeedInMenuBar)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            divider
            row(title: "Auto-tether Android USB", subtitle: "Uses kernel IOKit USB events (zero polling) to launch TetherKit and DHCP automatically on plug-in") {
                Toggle("", isOn: $state.autoTetherEnabled)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            divider
            row(title: "Desktop notifications", subtitle: "Alert on USB tether, download completion, failures, and data cap thresholds") {
                Toggle("", isOn: $state.notificationsEnabled)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
    }

    private var networkSection: some View {
        panel(title: "Network, Proxy & DNS-over-HTTPS") {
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
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            divider
            row(title: "Unified proxy port", subtitle: "SOCKS5 + HTTP CONNECT auto-detected on 127.0.0.1:\(String(state.localProxyPort))") {
                CapsuleButton(title: "Copy Export") { state.copyProxyCommand() }
            }
            divider
            row(title: "Extension bridge", subtitle: state.browserBridgePort.map { "127.0.0.1:\(String($0))" } ?? "Offline") {
                StatusPill(text: state.browserBridgePort != nil ? "listening" : "offline", color: state.browserBridgePort != nil ? Palette.mint : Theme.secondaryText)
            }
        }
    }

    private var downloadsSection: some View {
        panel(title: "Downloads") {
            row(title: "Save to", subtitle: state.defaultDestinationFolder.path) {
                CapsuleButton(title: "Choose...") { state.chooseDestinationFolder() }
            }
            divider
            row(title: "Auto-categorize subfolders", subtitle: "Sort into Installers, Archives, Videos, Documents, and Code") {
                Toggle("", isOn: $state.autoCategorize)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            divider
            row(title: "Streams per download", subtitle: "Dynamic chunks with automatic work stealing") {
                Stepper(value: $state.defaultConcurrency, in: 2...32, step: 2) {
                    Text("\(state.defaultConcurrency)").font(.system(size: 12, weight: .semibold, design: .monospaced)).frame(width: 26)
                }.fixedSize()
            }
            divider
            row(title: "Max simultaneous downloads", subtitle: "Extra files wait neatly in the queue") {
                Stepper(value: $state.maxConcurrentDownloads, in: 1...8, step: 1) {
                    Text("\(state.maxConcurrentDownloads)").font(.system(size: 12, weight: .semibold, design: .monospaced)).frame(width: 26)
                }.fixedSize()
            }
        }
    }

    private var dataCapsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            DataUsageCard(state: state, compact: false)

            panel(title: "Metered links & daily data caps") {
            if state.linkRows.isEmpty {
                Text("Connect an adapter to configure its daily data cap.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
            } else {
                ForEach(state.linkRows) { link in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("\(link.displayName) (\(link.name))")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                            Spacer()
                            Text("Today: \(ByteFormat.size(Int64(link.todayBytes)))")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.secondaryText)
                            Toggle("Metered", isOn: Binding(
                                get: { link.isMetered },
                                set: { state.setCapConfig(link: link.name, isMetered: $0, dailyCapMB: link.dailyCapMB > 0 ? link.dailyCapMB : 1500) }
                            ))
                            .toggleStyle(.switch).controlSize(.mini)
                        }

                        if link.isMetered {
                            HStack {
                                Text("Daily limit").font(.system(size: 11.5)).foregroundStyle(Theme.secondaryText)
                                Spacer()
                                ForEach([500, 1000, 1500, 2000, 5000], id: \.self) { mb in
                                    let label = mb >= 1000
                                        ? "\(Double(mb) / 1000.0 == floor(Double(mb) / 1000.0) ? "\(mb / 1000)" : String(format: "%.1f", Double(mb) / 1000.0)) GB"
                                        : "\(mb) MB"
                                    CapsuleButton(title: label, isSelected: link.dailyCapMB == mb) {
                                        state.setCapConfig(link: link.name, isMetered: true, dailyCapMB: mb)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
                divider
                HStack {
                    Text("Warns at 80% and stops routing new traffic through the link at 100%.")
                        .font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                    Spacer()
                    CapsuleButton(title: "Reset Today's Usage") { state.resetTodayUsage() }
                }
            }
            }
        }
    }

    private var setupSection: some View {
        panel(title: "Setup checks") {
            ForEach(state.setup.items) { item in
                PermissionRow(item: item) { state.setup.performAction(for: item) }
            }
            divider
            HStack {
                Text("No Accessibility, Screen Recording, Full Disk Access, or Location needed. Optional Automation prompt only when opening a browser's extensions tab.")
                    .font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                Spacer()
                CapsuleButton(title: "Re-scan") { Task { await state.setup.refresh(tetherState: state.tetherState) } }
            }
        }
    }

    private var aboutSection: some View {
        panel(title: "About Netwich") {
            HStack(spacing: 14) {
                NetwichBrand.appIcon(size: 54)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Netwich")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Version \(BrowserBridgeServer.appVersion) · MIT License")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.secondaryText)
                    Text("Native SwiftUI & Metal on macOS. Zero-dependency Rust core for Windows, macOS, and Linux.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                CapsuleButton(title: "GitHub", systemImage: "arrow.up.right") {
                    if let url = URL(string: "https://github.com/ParthKhansali/Netwich") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1)
    }

    private func panel<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
            VStack(spacing: 10) { content() }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .darkPanel(cornerRadius: 16)
    }

    private func row<Trailing: View>(title: String, subtitle: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                Text(subtitle).font(.system(size: 11.5)).foregroundStyle(Theme.secondaryText).lineLimit(2)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Onboarding View

struct OnboardingView: View {
    @Bindable var state: AppState
    var onFinish: () -> Void
    @State private var step = 0
    private let lastStep = 3

    var body: some View {
        ZStack {
            AmbientBackdrop(palette: .stack, animate: false)
            VStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(28)
                    .id(step)
                    .transition(.opacity)
                footer
            }
            .glassCard(cornerRadius: 24, tint: 0.72)
            .padding(18)
            .frame(width: 720, height: 560)
        }
        .preferredColorScheme(.dark)
        .task { await state.setup.refresh(tetherState: state.tetherState) }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case 0:
            VStack(spacing: 16) {
                Spacer()
                NetwichBrand.appIcon(size: 84)
                Text("Netwich")
                    .font(.system(size: 32, weight: .bold))
                    .tracking(-0.8)
                    .foregroundStyle(.white)
                Text("Stack your connections. Keep every transfer alive.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.secondaryText)
                VStack(alignment: .leading, spacing: 10) {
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
                Text("Pick your default mode").font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                Text("Switch anytime from Overview, the menu bar, or the browser extension.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                ForEach(AggregationMode.allCases) { m in
                    Button {
                        withAnimation(Motion.snappy) { state.mode = m }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: m.symbolName)
                                .foregroundStyle(state.mode == m ? Color.black : .white)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.title).font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(state.mode == m ? Color.black : .white)
                                Text(m.detail).font(.system(size: 11.5))
                                    .foregroundStyle(state.mode == m ? Color.black.opacity(0.68) : Theme.secondaryText)
                            }
                            Spacer()
                            if state.mode == m {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.black)
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 12).fill(state.mode == m ? Color.white : Color.white.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
        case 2:
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Setup checks").font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                    Spacer()
                    CapsuleButton(title: "Re-scan") { Task { await state.setup.refresh(tetherState: state.tetherState) } }
                }
                ScrollView(.vertical) {
                    VStack(spacing: 8) {
                        ForEach(state.setup.items) { item in
                            PermissionRow(item: item) { state.setup.performAction(for: item) }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        default:
            VStack(spacing: 14) {
                Spacer()
                ZStack {
                    Circle().fill(Color.white).frame(width: 66, height: 66)
                    Image(systemName: "checkmark").font(.system(size: 26, weight: .bold)).foregroundStyle(.black)
                }
                Text("You are ready").font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                Text("Add a link immediately for multi-link downloads, or press Start Stacking when you want system-wide routing.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                Spacer()
            }
        }
    }

    private func bullet(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).frame(width: 18)
            Text(text).font(.system(size: 12.5)).foregroundStyle(Theme.secondaryText)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Skip") { onFinish() }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .opacity(step == lastStep ? 0 : 1)
            Spacer()
            HStack(spacing: 5) {
                ForEach(0...lastStep, id: \.self) { index in
                    Capsule()
                        .fill(index == step ? Color.white : Color.white.opacity(0.20))
                        .frame(width: index == step ? 18 : 5, height: 5)
                        .animation(Motion.morph, value: step)
                }
            }
            Spacer()
            if step > 0 {
                CapsuleButton(title: "Back") { withAnimation(Motion.morph) { step -= 1 } }
            }
            CapsuleButton(title: step < lastStep ? "Continue" : "Open Netwich", prominent: true) {
                if step < lastStep { withAnimation(Motion.morph) { step += 1 } }
                else { onFinish() }
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }
}

// MARK: - Lightweight 7-Day Per-Connection Data Usage Card

struct DataUsageCard: View {
    @Bindable var state: AppState
    var compact: Bool = false

    private var days: [(key: String, label: String, bucket: DataUsageTracker.DailyBucket?)] {
        let cal = Calendar(identifier: .gregorian)
        let today = Date()
        let map = Dictionary(uniqueKeysWithValues: state.usageHistory.map { ($0.day, $0) })
        let shortFormatter = DateFormatter()
        shortFormatter.locale = Locale(identifier: "en_US_POSIX")
        shortFormatter.dateFormat = "EEE"
        return (0..<7).reversed().compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = DataUsageTracker.dayKey(date)
            let label = offset == 0 ? "Today" : shortFormatter.string(from: date)
            return (key, label, map[key])
        }
    }

    private var linkNames: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for link in state.linkRows {
            if seen.insert(link.name).inserted { ordered.append(link.name) }
        }
        for bucket in state.usageHistory {
            for name in bucket.bytesByLink.keys.sorted() {
                if seen.insert(name).inserted { ordered.append(name) }
            }
        }
        return ordered
    }

    private var totalsByLink: [String: UInt64] {
        var totals: [String: UInt64] = [:]
        for entry in days {
            guard let bucket = entry.bucket else { continue }
            for (name, bytes) in bucket.bytesByLink {
                totals[name, default: 0] &+= bytes
            }
        }
        return totals
    }

    private var sevenDayTotal: UInt64 {
        totalsByLink.values.reduce(0, &+)
    }

    private var peakDayBytes: UInt64 {
        max(1, days.compactMap { $0.bucket?.totalBytes }.max() ?? 1)
    }

    private func color(for linkName: String) -> Color {
        if let row = state.linkRows.first(where: { $0.name == linkName }) {
            return Palette.forKind(row.kind)
        }
        if linkName.hasPrefix("feth") { return Palette.amber }
        if linkName == "en0" { return Palette.accent }
        return Palette.mint
    }

    private func displayName(for linkName: String) -> String {
        if let row = state.linkRows.first(where: { $0.name == linkName }) {
            return "\(row.displayName) (\(linkName))"
        }
        if linkName.hasPrefix("feth") { return "USB Tether (\(linkName))" }
        if linkName == "en0" { return "Wi-Fi (en0)" }
        return linkName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Data usage · last 7 days")
                        .font(.system(size: compact ? 14 : 15, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Tracked per adapter in memory and flushed at most every 5s. No Location/SSID permission needed.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Text(ByteFormat.size(Int64(sevenDayTotal)))
                    .font(.system(size: compact ? 16 : 18, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
            }

            HStack(alignment: .bottom, spacing: 10) {
                ForEach(days, id: \.key) { entry in
                    let total = entry.bucket?.totalBytes ?? 0
                    let barHeight: CGFloat = compact ? 74 : 104
                    VStack(spacing: 6) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(0.05))
                                .frame(height: barHeight)

                            if total > 0, let bucket = entry.bucket {
                                let scaledHeight = max(6, barHeight * CGFloat(Double(total) / Double(peakDayBytes)))
                                VStack(spacing: 1.5) {
                                    ForEach(linkNames.reversed(), id: \.self) { name in
                                        let part = bucket.bytesByLink[name] ?? 0
                                        if part > 0 {
                                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                                .fill(color(for: name))
                                                .frame(height: max(3, scaledHeight * CGFloat(Double(part) / Double(total))))
                                        }
                                    }
                                }
                                .frame(height: scaledHeight, alignment: .bottom)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                        }
                        .help(tooltip(for: entry))

                        VStack(spacing: 1) {
                            Text(entry.label)
                                .font(.system(size: 10.5, weight: entry.label == "Today" ? .semibold : .medium))
                                .foregroundStyle(entry.label == "Today" ? .white : Theme.secondaryText)
                            Text(total > 0 ? ByteFormat.size(Int64(total)) : "0")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(Theme.tertiaryText)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            if !linkNames.isEmpty {
                HStack(spacing: 16) {
                    ForEach(linkNames.prefix(4), id: \.self) { name in
                        HStack(spacing: 6) {
                            Circle().fill(color(for: name)).frame(width: 7, height: 7)
                            Text(displayName(for: name))
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.secondaryText)
                            Text(ByteFormat.size(Int64(totalsByLink[name] ?? 0)))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white)
                        }
                    }
                    Spacer()
                }
            }
        }
        .padding(compact ? 16 : 18)
        .darkPanel(cornerRadius: 16)
    }

    private func tooltip(for entry: (key: String, label: String, bucket: DataUsageTracker.DailyBucket?)) -> String {
        guard let bucket = entry.bucket, bucket.totalBytes > 0 else {
            return "\(entry.label): 0 KB"
        }
        let breakdown = linkNames.compactMap { name -> String? in
            let b = bucket.bytesByLink[name] ?? 0
            return b > 0 ? "\(displayName(for: name)): \(ByteFormat.size(Int64(b)))" : nil
        }.joined(separator: ", ")
        return "\(entry.key) · \(ByteFormat.size(Int64(bucket.totalBytes))) (\(breakdown))"
    }
}

// MARK: - Menu Bar View

struct MenuBarView: View {
    @Bindable var state: AppState

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                NetwichBrand.mark(size: 14, isDarkSurface: true)
                Text("Netwich").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                Spacer()
                StatusPill(
                    text: state.isOn ? state.mode.shortTitle : "idle",
                    color: state.isOn ? Palette.mint : Theme.secondaryText,
                    pulsing: state.isOn
                )
            }

            HStack(spacing: 4) {
                ForEach(AggregationMode.allCases) { m in
                    let active = state.mode == m
                    Button {
                        state.mode = m
                    } label: {
                        Text(m.shortTitle)
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                            .background(Capsule().fill(active ? Color.white : Color.clear))
                            .foregroundStyle(active ? Color.black : Theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Capsule().fill(Color.white.opacity(0.08)))

            VStack(spacing: 9) {
                HStack(alignment: .lastTextBaseline) {
                    Text(ByteFormat.rate(state.currentDownloadSpeedBytesPerSec))
                        .font(.system(size: 24, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                    Spacer()
                    Text("\(state.enabledLinkCount) \(state.enabledLinkCount == 1 ? "link" : "links")")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                }

                Sparkline(values: state.speedHistory, secondary: state.uploadHistory, tint: .white, secondaryTint: Palette.mint, lineWidth: 1.5)
                    .frame(height: 36)

                ForEach(state.linkRows.prefix(4)) { link in
                    HStack(spacing: 6) {
                        Image(systemName: link.kind.symbolName)
                            .font(.system(size: 9.5))
                            .foregroundStyle(link.enabled ? .white : Theme.tertiaryText)
                            .frame(width: 13)
                        Text(link.displayName).font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                        Text(ByteFormat.rtt(link.rttMs))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Theme.tertiaryText)
                        Spacer()
                        Text(link.enabled ? ByteFormat.rate(link.downBytesPerSecond) : "off")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .padding(12)
            .darkPanel(cornerRadius: 12)

            HStack(spacing: 6) {
                Image(systemName: "cable.connector")
                    .font(.system(size: 10))
                    .foregroundStyle(state.tetherState.isConnected ? Palette.mint : Theme.secondaryText)
                Text("USB Tether: \(state.tetherState.shortLabel)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                if case .connected = state.tetherState {
                    Button("Disconnect") { state.disconnectUSBTether() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                } else if state.tetherState == .watching {
                    Button("Connect") { state.connectUSBTether() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.05)))

            CapsuleButton(
                title: state.isOn ? "Stop Stacking" : "Start Stacking",
                leadingImage: state.isOn ? "stop.fill" : "bolt.fill",
                prominent: true
            ) {
                Task { await state.setOn(!state.isOn) }
            }
            .frame(maxWidth: .infinity)
            .disabled(state.phase == .activating)

            HStack {
                Button("Open Netwich") { state.activateWindow() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                Spacer()
                Button("Copy Proxy") { state.copyProxyCommand() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                Button("Quit") {
                    state.cleanupOnQuit()
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(14)
        .frame(width: 300)
        .background(Theme.sidebar)
        .preferredColorScheme(.dark)
    }
}
