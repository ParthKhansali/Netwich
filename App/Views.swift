import AppKit
import MergeKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Formatting

enum ByteFormat {
    static func rate(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond.isFinite, bytesPerSecond > 0 else { return "0 KB/s" }
        if bytesPerSecond >= 1_000_000_000 { return String(format: "%.2f GB/s", bytesPerSecond / 1_000_000_000) }
        if bytesPerSecond >= 1_000_000 { return String(format: "%.1f MB/s", bytesPerSecond / 1_000_000) }
        if bytesPerSecond >= 1_000 { return String(format: "%.0f KB/s", bytesPerSecond / 1_000) }
        return String(format: "%.0f B/s", bytesPerSecond)
    }

    static func size(_ bytes: Int64) -> String {
        guard bytes >= 0 else { return "Unknown" }
        if bytes == 0 { return "0 KB" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "--" }
        if seconds < 60 { return "\(Int(seconds))s" }
        if seconds < 3600 { return "\(Int(seconds) / 60)m \(Int(seconds) % 60)s" }
        return "\(Int(seconds) / 3600)h \((Int(seconds) % 3600) / 60)m"
    }

    static func rtt(_ value: Double) -> String {
        guard value > 0 else { return "--" }
        return String(format: "%.0f ms", value)
    }
}

// MARK: - Root Shell

struct RootView: View {
    @Bindable var state: AppState
    @State private var tab: Tab = .overview
    @State private var connectionsSubTab: ConnectionsPage.SubTab = .adapters
    @State private var downloadsSubTab: DownloadsPage.SubTab = .queue
    @State private var windowState = WindowState()
    @State private var flowsOpen = false
    @State private var showNewDownload = false
    @State private var showBatchDownload = false
    @State private var showSetup = false
    @State private var isDropTargeted = false
    @AppStorage("hasOnboarded.v3") private var hasOnboarded = false

    enum Tab: String, CaseIterable, Identifiable {
        case overview, connections, downloads, history, diagnostics, settings

        static let sidebarPrimary: [Tab] = [
            .overview, .connections, .downloads, .history, .diagnostics
        ]

        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: return "Overview"
            case .connections: return "Connections"
            case .downloads: return "Downloads"
            case .history: return "History"
            case .diagnostics: return "Diagnostics"
            case .settings: return "Settings"
            }
        }

        var shortcutHint: String {
            switch self {
            case .overview: return " (Cmd+1)"
            case .connections: return " (Cmd+2)"
            case .downloads: return " (Cmd+3)"
            case .history: return " (Cmd+4)"
            case .diagnostics: return " (Cmd+5)"
            case .settings: return " (Cmd+6)"
            }
        }

        var icon: String {
            switch self {
            case .overview: return "square.grid.2x2"
            case .connections: return "arrow.triangle.branch"
            case .downloads: return "arrow.down.circle"
            case .history: return "clock"
            case .diagnostics: return "waveform.path.ecg"
            case .settings: return "gearshape"
            }
        }

        var filledIcon: String {
            switch self {
            case .overview: return "square.grid.2x2.fill"
            case .connections: return "arrow.triangle.branch"
            case .downloads: return "arrow.down.circle.fill"
            case .history: return "clock.fill"
            case .diagnostics: return "waveform.path.ecg"
            case .settings: return "gearshape.fill"
            }
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = ShellLayout(width: geometry.size.width, flowsOpen: flowsOpen)

            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    if layout.showsSidebar {
                        AppSidebar(
                            state: state,
                            tab: $tab,
                            flowsOpen: $flowsOpen,
                            onSetup: { showSetup = true }
                        )
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    }

                    MainArea(
                        state: state,
                        window: windowState,
                        tab: $tab,
                        connectionsSubTab: $connectionsSubTab,
                        downloadsSubTab: $downloadsSubTab,
                        flowsOpen: $flowsOpen,
                        onNewDownload: { showNewDownload = true },
                        onBatchDownload: { showBatchDownload = true }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()

                    if flowsOpen {
                        LiveFlowsPanel(state: state) {
                            withAnimation(Motion.panel) { flowsOpen = false }
                        }
                        .frame(width: layout.panelWidth)
                        .transition(.move(edge: .trailing))
                    }
                }
                .environment(\.showsSidebar, layout.showsSidebar)

                if !layout.showsSidebar {
                    CompactTopNav(state: state, tab: $tab, flowsOpen: $flowsOpen)
                        .padding(.top, 5)
                        .padding(.leading, windowState.isFullScreen ? 16 : 94)
                        .transition(.opacity)
                        .zIndex(2)
                }

                if isDropTargeted {
                    dropOverlay.zIndex(4)
                }

                if !windowState.isFullScreen {
                    TrafficLightPill(window: windowState).zIndex(3)
                }
            }
            .animation(Motion.panel, value: layout.showsSidebar)
        }
        .background(Theme.background)
        .background(WindowChrome(state: windowState, keepRunningOnClose: { state.keepRunningOnClose }))
        .preferredColorScheme(.dark)
        .ignoresSafeArea()
        .frame(minWidth: 680, minHeight: 540)
        .sheet(isPresented: $showNewDownload) {
            NewDownloadSheet(state: state, isPresented: $showNewDownload)
        }
        .sheet(isPresented: $showBatchDownload) {
            BatchDownloadSheet(state: state, isPresented: $showBatchDownload)
        }
        .sheet(isPresented: $showSetup) {
            OnboardingView(state: state) {
                hasOnboarded = true
                showSetup = false
            }
        }
        .task {
            await state.bootstrap()
            if let snapDir = ProcessInfo.processInfo.environment["NETWICH_SNAPSHOT_DIR"], !snapDir.isEmpty {
                hasOnboarded = true
                await captureSnapshots(to: snapDir)
                return
            }
            if !hasOnboarded { showSetup = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openNewDownloadSheet)) { _ in
            showNewDownload = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .openBatchDownloadSheet)) { _ in
            showBatchDownload = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSetupSheet)) { _ in
            showSetup = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleFlowsPanel)) { _ in
            withAnimation(Motion.panel) { flowsOpen.toggle() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .selectTab)) { note in
            guard let raw = note.object as? String else { return }
            if raw == "tethering" {
                connectionsSubTab = .tethering
                withAnimation(Motion.route) { tab = .connections }
            } else if raw == "rules" {
                connectionsSubTab = .rules
                withAnimation(Motion.route) { tab = .connections }
            } else if raw == "extensionPack" || raw == "browser" {
                downloadsSubTab = .browser
                withAnimation(Motion.route) { tab = .downloads }
            } else if let next = Tab(rawValue: raw) {
                withAnimation(Motion.route) { tab = next }
            }
        }
        .onDrop(of: [.url, .plainText], isTargeted: $isDropTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
                    Task { @MainActor in
                        state.addDownload(url: url)
                        withAnimation(Motion.route) { tab = .downloads }
                    }
                }
            }
            return true
        }
    }

    private var dropOverlay: some View {
        ZStack {
            Color.black.opacity(0.68)
            VStack(spacing: 12) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.white)
                Text("Drop a link to download")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                Text("Netwich splits it across every active adapter.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(32)
            .glassCard(cornerRadius: 22)
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private func captureSnapshots(to dir: String) async {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        guard let window = NSApplication.shared.windows.first else { return }
        window.appearance = NSAppearance(named: .darkAqua)
        window.setContentSize(NSSize(width: 1180, height: 800))
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)

        func snap(_ name: String) async {
            try? await Task.sleep(nanoseconds: 650_000_000)
            window.displayIfNeeded()
            let out = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
            let wid = window.windowNumber
            if wid > 0 {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                proc.arguments = ["-x", "-o", "-l", String(wid), out.path]
                try? proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: out.path) {
                    return
                }
            }
            if let contentView = window.contentView,
               let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
                contentView.cacheDisplay(in: contentView.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: out)
                }
            }
        }

        await snap("overview")

        flowsOpen = true
        await snap("flows")
        flowsOpen = false

        tab = .connections
        connectionsSubTab = .adapters
        await snap("connections")

        connectionsSubTab = .rules
        await snap("rules")

        connectionsSubTab = .tethering
        await snap("tethering")

        tab = .downloads
        downloadsSubTab = .queue
        await snap("downloads")

        downloadsSubTab = .browser
        await snap("extensionPack")

        tab = .history
        await snap("history")

        tab = .diagnostics
        await snap("diagnostics")

        tab = .settings
        await snap("settings")

        tab = .overview
        window.setContentSize(NSSize(width: 780, height: 700))
        await snap("narrow")

        state.cleanupOnQuit()
        NSApplication.shared.terminate(nil)
    }
}

// MARK: - Main Content Area

private struct MainArea: View {
    @Bindable var state: AppState
    let window: WindowState
    @Binding var tab: RootView.Tab
    @Binding var connectionsSubTab: ConnectionsPage.SubTab
    @Binding var downloadsSubTab: DownloadsPage.SubTab
    @Binding var flowsOpen: Bool
    var onNewDownload: () -> Void
    var onBatchDownload: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                OverviewPage(
                    state: state,
                    window: window,
                    onNewDownload: onNewDownload,
                    onOpenConnections: { sub in
                        connectionsSubTab = sub
                        withAnimation(Motion.route) { tab = .connections }
                    },
                    onOpenDownloads: {
                        downloadsSubTab = .queue
                        withAnimation(Motion.route) { tab = .downloads }
                    },
                    onOpenDiagnostics: { withAnimation(Motion.route) { tab = .diagnostics } },
                    onOpenBrowser: {
                        downloadsSubTab = .browser
                        withAnimation(Motion.route) { tab = .downloads }
                    },
                    onToggleFlows: { withAnimation(Motion.panel) { flowsOpen.toggle() } }
                )
                .opacity(tab == .overview ? 1 : 0)
                .allowsHitTesting(tab == .overview)
                .environment(\.isPageVisible, tab == .overview)

                if tab != .overview {
                    Group {
                        switch tab {
                        case .overview:
                            EmptyView()
                        case .connections:
                            ConnectionsPage(state: state, subTab: $connectionsSubTab)
                        case .downloads:
                            DownloadsPage(state: state, scope: .active, subTab: $downloadsSubTab, onNewDownload: onNewDownload, onBatchDownload: onBatchDownload)
                        case .history:
                            DownloadsPage(state: state, scope: .completed, subTab: .constant(.queue), onNewDownload: onNewDownload, onBatchDownload: onBatchDownload)
                        case .diagnostics:
                            DiagnosticsPage(state: state)
                        case .settings:
                            SettingsView(state: state)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.background)
                    .id(tab)
                    .transition(.opacity)
                    .environment(\.isPageVisible, true)
                }
            }
            .animation(Motion.fade, value: tab)

            if let toast = state.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.mint)
                    Text(toast)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassPill(tint: 0.65)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let error = state.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.amber)
                    Text(error)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassPill(tint: 0.65)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.bar, value: state.toastMessage)
        .animation(Motion.bar, value: state.errorMessage)
        .background(Theme.background)
    }
}

// MARK: - Overview Page

private struct OverviewPage: View {
    @Bindable var state: AppState
    let window: WindowState
    var onNewDownload: () -> Void
    var onOpenConnections: (ConnectionsPage.SubTab) -> Void
    var onOpenDownloads: () -> Void
    var onOpenDiagnostics: () -> Void
    var onOpenBrowser: () -> Void
    var onToggleFlows: () -> Void

    @Environment(\.isPageVisible) private var isPageVisible
    @Environment(\.showsSidebar) private var showsSidebar
    @AppStorage("animatedBackgrounds") private var animated = true

    var body: some View {
        GeometryReader { geo in
            let isCompact = geo.size.width < 920
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 26) {
                    OverviewHero(
                        state: state,
                        animate: animated && isPageVisible && window.isVisible && (state.isOn || state.activeDownloadsCount > 0),
                        showsSidebar: showsSidebar,
                        isCompact: isCompact,
                        onNewDownload: onNewDownload,
                        onOpenBrowser: onOpenBrowser,
                        onToggleFlows: onToggleFlows
                    )

                    ConnectionsOverviewSection(
                        state: state,
                        isCompact: isCompact,
                        onOpenAdapters: { onOpenConnections(.adapters) },
                        onOpenTethering: { onOpenConnections(.tethering) }
                    )
                    .padding(.horizontal, Theme.gutter)

                    RoutingModesSection(state: state, isCompact: isCompact)
                        .padding(.horizontal, Theme.gutter)

                    if state.activeDownloadsCount > 0 {
                        OverviewDownloadsList(state: state, onOpenDownloads: onOpenDownloads)
                            .padding(.horizontal, Theme.gutter)
                    }

                    OverviewToolsSection(
                        state: state,
                        isCompact: isCompact,
                        onOpenDiagnostics: onOpenDiagnostics,
                        onOpenBrowser: onOpenBrowser
                    )
                    .padding(.horizontal, Theme.gutter)
                }
                .padding(.bottom, Theme.bottomRoom)
            }
            .scrollIndicators(.never)
            .ignoresSafeArea()
        }
    }
}

private struct OverviewHero: View {
    @Bindable var state: AppState
    let animate: Bool
    let showsSidebar: Bool
    let isCompact: Bool
    var onNewDownload: () -> Void
    var onOpenBrowser: () -> Void
    var onToggleFlows: () -> Void

    private var heroPalette: AmbientPalette {
        AmbientPalette.heroBackdrop(
            mode: state.mode,
            isActive: state.isOn || state.activeDownloadsCount > 0,
            hasError: state.errorMessage != nil
        )
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            AmbientBackdrop(palette: heroPalette, animate: animate)
                .id(heroPalette)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.9), value: heroPalette)

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.28), location: 0),
                    .init(color: .clear, location: 0.25),
                    .init(color: .black.opacity(0.55), location: 0.72),
                    .init(color: .black, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 8) {
                    Spacer()
                    if showsSidebar {
                        if let port = state.browserBridgePort {
                            statusPillButton(text: "Bridge :\(String(port))", color: Palette.mint, pulsing: false, help: "Open Browser Extension settings") {
                                onOpenBrowser()
                            }
                        }
                        statusPillButton(
                            text: state.isLocalProxyRunning ? "Proxy :\(String(state.localProxyPort))" : "Proxy Off",
                            color: state.isOn ? Palette.mint : (state.isLocalProxyRunning ? Palette.cyan : Theme.secondaryText),
                            pulsing: state.isOn,
                            help: "Copy terminal proxy export command"
                        ) {
                            state.copyProxyCommand()
                        }
                        statusPillButton(
                            text: "\(state.activeFlows.count) Flows",
                            color: state.activeFlows.isEmpty ? Theme.secondaryText : Palette.accent,
                            pulsing: !state.activeFlows.isEmpty,
                            help: "Toggle Live Flows panel (Cmd+L)",
                            action: onToggleFlows
                        )
                    } else {
                        statusPillButton(
                            text: "Proxy :\(String(state.localProxyPort))",
                            color: state.isOn ? Palette.mint : Palette.cyan,
                            pulsing: state.isOn,
                            help: "Copy terminal proxy export command"
                        ) {
                            state.copyProxyCommand()
                        }
                    }
                }
                .padding(.top, showsSidebar ? 7 : 5)
                .padding(.trailing, 18)
                .padding(.leading, Theme.gutter)

                if isCompact {
                    VStack(alignment: .leading, spacing: 18) {
                        heroIdentity
                        HeroTelemetryCard(state: state)
                    }
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 18)
                } else {
                    HStack(alignment: .bottom, spacing: 24) {
                        heroIdentity
                            .frame(maxWidth: .infinity, alignment: .leading)

                        HeroTelemetryCard(state: state)
                            .frame(width: 368)
                    }
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 18)
                }
            }
            .padding(.top, showsSidebar ? 0 : 0)
        }
        .clipped()
    }

    private var heroIdentity: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                LiveDot(color: state.isOn ? Palette.mint : Palette.accent, size: 6.5, pulsing: state.isOn)
                Text("MULTI-LINK AGGREGATOR · \(state.mode.title.uppercased())")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(.white.opacity(0.72))
            }
            .padding(.bottom, 10)

            Text(primaryHeadline)
                .font(.system(size: isCompact ? 30 : 38, weight: .bold))
                .tracking(-0.9)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(subtitleLine)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.68))
                .lineLimit(2)
                .padding(.top, 6)

            HStack(spacing: 10) {
                CapsuleButton(
                    title: state.isOn ? "Stop Stacking" : "Start Stacking",
                    leadingImage: state.isOn ? "stop.fill" : "bolt.fill",
                    prominent: true
                ) {
                    Task { await state.setOn(!state.isOn) }
                }
                .disabled(state.phase == .activating)

                CapsuleButton(
                    title: "New Download",
                    leadingImage: "plus",
                    action: onNewDownload
                )

                CapsuleButton(
                    title: "Copy Proxy",
                    leadingImage: "terminal"
                ) {
                    state.copyProxyCommand()
                }
            }
            .padding(.top, 18)
        }
    }

    private func statusPillButton(text: String, color: Color, pulsing: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                LiveDot(color: color, size: 5.5, pulsing: pulsing)
                Text(text.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.92))
            }
            .padding(.horizontal, 11)
            .frame(height: 26)
            .glassPill(tint: 0.40)
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle(scale: 0.95))
        .help(help)
    }

    private var primaryHeadline: String {
        if state.currentDownloadSpeedBytesPerSec > 10_000 {
            return ByteFormat.rate(state.currentDownloadSpeedBytesPerSec)
        }
        if state.isOn {
            return "Stacking active"
        }
        return "Combine your links"
    }

    private var subtitleLine: String {
        let linkWord = state.enabledLinkCount == 1 ? "adapter" : "adapters"
        if state.activeDownloadsCount > 0 {
            return "\(state.activeDownloadsCount) active download\(state.activeDownloadsCount == 1 ? "" : "s") across \(state.enabledLinkCount) \(linkWord) · \(ByteFormat.size(Int64(state.totalBytesRoutedToday))) today"
        }
        if state.isOn {
            return "\(state.enabledLinkCount) \(linkWord) active · Local proxy on 127.0.0.1:\(String(state.localProxyPort)) · \(ByteFormat.size(Int64(state.totalBytesRoutedToday))) today"
        }
        return "\(state.enabledLinkCount) \(linkWord) ready · Zero-admin downloads & SOCKS5/HTTP proxy on 127.0.0.1:\(String(state.localProxyPort))"
    }
}

private struct HeroTelemetryCard: View {
    @Bindable var state: AppState

    private var isLive: Bool {
        state.currentDownloadSpeedBytesPerSec > 1000 || state.currentUploadSpeedBytesPerSec > 1000
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text("THROUGHPUT · 60S")
                    .microLabel(.white.opacity(0.60))
                Spacer()
                HStack(spacing: 5) {
                    LiveDot(color: isLive ? Palette.mint : Theme.tertiaryText, size: 5.5, pulsing: isLive)
                    Text(isLive ? "LIVE" : "IDLE")
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(isLive ? Palette.mint : Theme.secondaryText)
                }
            }

            HStack(spacing: 18) {
                telemetryValue("Down", ByteFormat.rate(state.currentDownloadSpeedBytesPerSec), .white)
                telemetryValue("Up", ByteFormat.rate(state.currentUploadSpeedBytesPerSec), Palette.mint)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("PEAK").microLabel(.white.opacity(0.45))
                    Text(ByteFormat.rate(state.peakSpeedBytesPerSec))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.75))
                }
            }

            Sparkline(
                values: state.speedHistory,
                secondary: state.uploadHistory,
                tint: .white,
                secondaryTint: Palette.mint,
                lineWidth: 1.8,
                fills: true,
                showsGrid: true
            )
            .frame(height: 68)

            HStack(spacing: 10) {
                if state.linkRows.isEmpty {
                    Text("No network adapters detected")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    ForEach(state.linkRows.prefix(3)) { link in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(link.enabled ? Palette.forKind(link.kind) : Theme.tertiaryText)
                                .frame(width: 6, height: 6)
                            Text(link.displayName)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(link.enabled ? 0.88 : 0.45))
                            Text(ByteFormat.rate(link.downBytesPerSecond))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
                Spacer(minLength: 0)
                Text(ByteFormat.size(Int64(state.totalBytesRoutedToday)))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.48))
        )
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
                .opacity(0.45)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.75)
        )
    }

    private func telemetryValue(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).microLabel(.white.opacity(0.45))
            Text(value)
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
        }
    }
}

// MARK: - Overview Connections Grid

private struct ConnectionsOverviewSection: View {
    @Bindable var state: AppState
    let isCompact: Bool
    var onOpenAdapters: () -> Void
    var onOpenTethering: () -> Void

    var body: some View {
        let columns = isCompact
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                SectionHeader(title: "Connections", action: onOpenAdapters)
                Text("\(state.enabledLinkCount) active")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.leading, 4)
                Spacer()
                Button(action: onOpenTethering) {
                    HStack(spacing: 5) {
                        Image(systemName: "cable.connector").font(.system(size: 10.5))
                        Text("USB Tether Guide")
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(state.linkRows) { link in
                    OverviewAdapterCard(state: state, link: link)
                }

                if state.linkRows.count < 2 {
                    AddSecondLinkCard(state: state, action: onOpenTethering)
                }
            }
        }
    }
}

private struct OverviewAdapterCard: View {
    @Bindable var state: AppState
    let link: LinkRow
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                LinkIconBadge(kind: link.kind, isEnabled: link.enabled, isLive: link.isLive, size: 36)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(link.displayName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(link.name.uppercased())
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                    HStack(spacing: 6) {
                        Text(link.healthLabel)
                            .font(.system(size: 11.5))
                            .foregroundStyle(link.isCapped ? Palette.rose : (link.isLive ? Palette.mint : Theme.secondaryText))
                        Text("·")
                            .foregroundStyle(Theme.tertiaryText)
                        Text(link.role.title)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.secondaryText)
                    }
                }

                Spacer(minLength: 6)

                Toggle("", isOn: Binding(get: { link.enabled }, set: { state.setLink(link.id, enabled: $0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help(link.enabled ? "Disable \(link.displayName)" : "Enable \(link.displayName)")
            }

            HStack(spacing: 0) {
                stat("Down", link.enabled ? ByteFormat.rate(link.downBytesPerSecond) : "Off")
                stat("Latency", ByteFormat.rtt(link.rttMs))
                stat("Today", ByteFormat.size(Int64(link.todayBytes)))
            }

            if link.isMetered, let fraction = link.capFraction {
                VStack(alignment: .leading, spacing: 4) {
                    MeterBar(
                        fraction: fraction,
                        tint: fraction >= 1.0 ? Palette.rose : (fraction >= 0.8 ? Palette.amber : Palette.mint),
                        height: 3.5
                    )
                    Text("Daily cap: \(Int(fraction * 100))% of \(link.dailyCapMB) MB")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
        }
        .padding(16)
        .darkPanel(cornerRadius: 15, strokeOpacity: isHovered ? 0.14 : 0.08)
        .opacity(link.enabled ? 1 : 0.65)
        .onHover { isHovered = $0 }
        .animation(Motion.fade, value: isHovered)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).microLabel()
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AddSecondLinkCard: View {
    @Bindable var state: AppState
    let action: () -> Void
    @State private var isHovered = false

    private var dotColor: Color {
        switch state.tetherState {
        case .connected: return Palette.mint
        case .watching: return Palette.accent
        case .detecting, .connecting: return Palette.cyan
        case .needsPermission, .error: return Palette.amber
        case .disabled, .unavailable: return Theme.tertiaryText
        }
    }

    private var titleText: String {
        switch state.tetherState {
        case .watching: return "USB Auto-Tether ready"
        case .detecting: return "Checking USB device..."
        case .connecting: return "Connecting phone tether..."
        case .connected(_, let ip, _, _): return "USB Tether live (\(ip))"
        case .needsPermission: return "USB Auto-Tether needs setup"
        case .error: return "Check phone cable"
        case .disabled: return "USB Auto-Tether paused"
        case .unavailable: return "Add a second connection"
        }
    }

    private var subtitleText: String {
        switch state.tetherState {
        case .watching:
            return "Plug in your phone over USB to connect automatically and stack with Wi-Fi. Zero idle CPU."
        case .detecting:
            return "USB change detected via IOKit. Checking for an RNDIS tethering device."
        case .connecting(let detail):
            return detail
        case .connected(_, _, let router, _):
            return "Gateway \(router). Combining bandwidth automatically."
        case .needsPermission:
            return "One-time passwordless sudoers setup enables automatic Android USB tethering."
        case .error(let message):
            return message
        case .disabled:
            return "Turn Auto-Tether back on in USB Tethering to auto-connect on cable plug-in."
        case .unavailable:
            return "Plug in iPhone USB (native) or install tetherkit-cli for automatic Android USB tethering."
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(dotColor.opacity(isHovered ? 0.18 : 0.12))
                        .frame(width: 36, height: 36)
                    if state.tetherState.isBusy {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "cable.connector")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(dotColor)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(titleText)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        LiveDot(
                            color: dotColor,
                            size: 5.5,
                            pulsing: state.tetherState.isBusy || state.tetherState.isConnected
                        )
                    }
                    Text(subtitleText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.tertiaryText)
                    .offset(x: isHovered ? 2 : 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(isHovered ? Theme.elevated : Theme.panel.opacity(0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(Color.white.opacity(isHovered ? 0.24 : 0.12), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.99))
        .onHover { isHovered = $0 }
        .animation(Motion.hover, value: isHovered)
    }
}

// MARK: - Routing Modes Grid (All 4 Visible Side-by-Side)

private struct RoutingModesSection: View {
    @Bindable var state: AppState
    let isCompact: Bool

    var body: some View {
        let columns = isCompact
            ? [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
            : [
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12)
            ]

        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("ROUTING MODE")
                    .microLabel()
                Text("Choose how traffic is split across your links")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
            }

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(AggregationMode.allCases) { item in
                    ModeTile(mode: item, isSelected: state.mode == item) {
                        withAnimation(Motion.snappy) { state.mode = item }
                    }
                }
            }
        }
    }
}

private struct ModeTile: View {
    let mode: AggregationMode
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: mode.symbolName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.black : .white)
                    Spacer()
                    if isSelected {
                        Text("ACTIVE")
                            .font(.system(size: 9, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(.black.opacity(0.60))
                    }
                }

                Spacer(minLength: 4)

                Text(mode.title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isSelected ? Color.black : .white)
                Text(mode.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? Color.black.opacity(0.68) : Theme.secondaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 114, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isSelected ? Color(white: 0.93) : (isHovered ? Theme.surface : Theme.panel))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(isSelected ? 0 : (isHovered ? 0.14 : 0.08)), lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .onHover { isHovered = $0 }
        .animation(Motion.hover, value: isHovered)
    }
}

// MARK: - Overview Active Downloads & Tools

private struct OverviewDownloadsList: View {
    @Bindable var state: AppState
    var onOpenDownloads: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "In Progress", action: onOpenDownloads)

            VStack(spacing: 4) {
                ForEach(state.downloads.filter { $0.status != .completed }.prefix(4)) { item in
                    DownloadListRow(state: state, item: item)
                }
            }
            .padding(6)
            .darkPanel(cornerRadius: 14)
        }
    }
}

private struct DownloadListRow: View {
    @Bindable var state: AppState
    let item: DownloadItem
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            FileGlyph(filename: item.filename, isActive: item.status == .downloading)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(item.filename)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer()
                    Text(ByteFormat.rate(item.speedBytesPerSec))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.secondaryText)
                    Text("\(Int(item.progress * 100))%")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .frame(width: 38, alignment: .trailing)
                }
                MeterBar(fraction: item.progress, tint: .white, height: 3.5, animated: item.status == .downloading)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isHovered ? Theme.hover : .clear))
        .onHover { isHovered = $0 }
    }
}

private struct OverviewToolsSection: View {
    @Bindable var state: AppState
    let isCompact: Bool
    var onOpenDiagnostics: () -> Void
    var onOpenBrowser: () -> Void

    var body: some View {
        let columns = isCompact
            ? [GridItem(.flexible())]
            : [
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12)
            ]

        VStack(alignment: .leading, spacing: 12) {
            Text("QUICK TOOLS")
                .microLabel()

            LazyVGrid(columns: columns, spacing: 12) {
                speedCheckCard
                diagnosticsCard
                browserCard
            }
        }
    }

    private var speedCheckCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "speedometer")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Speed Check")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                if case .running = state.benchmarkPhase {
                    ProgressView().controlSize(.mini)
                } else {
                    CapsuleButton(title: "Run") {
                        Task { await state.runBenchmark() }
                    }
                }
            }
            .frame(height: 28)

            switch state.benchmarkPhase {
            case .running(let stage, let progress, _):
                Text(stage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                MeterBar(fraction: progress, tint: .white, height: 3.5)
            case .completed(let result):
                HStack(spacing: 8) {
                    Text("\(ByteFormat.rate(result.bestSingleSpeed)) → \(ByteFormat.rate(result.combinedSpeed))")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                    if result.isAccelerated {
                        StatusPill(text: "+\(Int(result.speedGainPercent))%", color: Palette.mint, showsDot: false)
                    }
                }
            case .failed(let msg):
                Text(msg)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.amber)
                    .lineLimit(2)
            case .idle:
                Text("Compare best single link against combined multi-link speed.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
        .darkPanel(cornerRadius: 14)
    }

    private var diagnosticsCard: some View {
        Button(action: onOpenDiagnostics) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Diagnostics")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(Theme.tertiaryText)
                }
                .frame(height: 28)

                Text(diagnosticsSummary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(15)
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
            .darkPanel(cornerRadius: 14)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }

    private var browserCard: some View {
        Button(action: onOpenBrowser) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Browser Bridge")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer()
                    LiveDot(color: state.browserBridgePort != nil ? Palette.mint : Palette.rose, size: 6, pulsing: false)
                }
                .frame(height: 28)

                Text(state.browserBridgePort.map { "Listening on 127.0.0.1:\(String($0)). Send Chrome, Brave, Edge, Arc, or Firefox downloads directly here." }
                     ?? "Local extension bridge is offline. Open to check setup.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(15)
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
            .darkPanel(cornerRadius: 14)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }

    private var diagnosticsSummary: String {
        if state.diagnostics.isEmpty {
            return "Test latency, jitter, packet loss, DNS health, public IPs, and captive portals."
        }
        let unhealthy = state.diagnostics.filter { !$0.isHealthy }.count
        if unhealthy == 0 {
            return "All \(state.diagnostics.count) scanned adapter\(state.diagnostics.count == 1 ? "" : "s") reported healthy."
        }
        return "\(unhealthy) of \(state.diagnostics.count) adapter\(state.diagnostics.count == 1 ? "" : "s") need attention."
    }
}
