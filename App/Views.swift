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

    static func mbps(_ value: Double) -> String {
        value >= 1 ? String(format: "%.0f Mbps", value) : "Auto"
    }

    static func rtt(_ value: Double) -> String {
        guard value > 0 else { return "--" }
        return String(format: "%.0f ms", value)
    }
}

// MARK: - Root Shell

struct RootView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    @State private var tab: Tab = .overview
    @State private var showNewDownload = false
    @State private var showBatchDownload = false
    @State private var showSetup = false
    @State private var isDropTargeted = false
    @State private var snapshotScheme: ColorScheme? = nil
    @AppStorage("hasOnboarded.v3") private var hasOnboarded = false

    enum Tab: String, CaseIterable, Identifiable {
        case overview, connections, downloads, history, diagnostics, extensionPack, settings

        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: return "Overview"
            case .connections: return "Connections"
            case .downloads: return "Downloads"
            case .history: return "History"
            case .diagnostics: return "Diagnostics"
            case .extensionPack: return "Browser"
            case .settings: return "Settings"
            }
        }

        var icon: String {
            switch self {
            case .overview: return "gauge.with.needle.fill"
            case .connections: return "arrow.triangle.branch"
            case .downloads: return "arrow.down.circle.fill"
            case .history: return "clock.arrow.circlepath"
            case .diagnostics: return "waveform.path.ecg"
            case .extensionPack: return "puzzlepiece.extension.fill"
            case .settings: return "gearshape.fill"
            }
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            AuroraBackdrop(isActive: state.isOn)

            HStack(spacing: 0) {
                Sidebar(state: state, tab: $tab, onSetup: { showSetup = true })
                    .frame(width: 224)

                VStack(spacing: 0) {
                    PageHeader(title: tab.title, subtitle: subtitle) { headerActions }
                    Divider()
                        .overlay(Palette.cardBorder(scheme, opacity: 0.08))
                        .padding(.horizontal, 20)

                    Group {
                        switch tab {
                        case .overview:
                            OverviewPage(
                                state: state,
                                onNewDownload: { showNewDownload = true },
                                onOpenDownloads: { withAnimation(Motion.morph) { tab = .downloads } },
                                onOpenConnections: { withAnimation(Motion.morph) { tab = .connections } }
                            )
                        case .connections:
                            ConnectionsPage(state: state)
                        case .downloads:
                            DownloadsPage(
                                state: state,
                                scope: .active,
                                onNewDownload: { showNewDownload = true },
                                onBatchDownload: { showBatchDownload = true }
                            )
                        case .history:
                            DownloadsPage(
                                state: state,
                                scope: .completed,
                                onNewDownload: { showNewDownload = true },
                                onBatchDownload: { showBatchDownload = true }
                            )
                        case .diagnostics:
                            DiagnosticsPage(state: state)
                        case .extensionPack:
                            ExtensionPage(state: state)
                        case .settings:
                            SettingsView(state: state)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(tab)
                    .transition(.opacity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassSurface(cornerRadius: 22, elevated: true, strokeOpacity: 0.10)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .padding(.trailing, 12)
            }

            if isDropTargeted {
                dropOverlay
            }

            if let toast = state.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.readable(Palette.mint, scheme: scheme))
                    Text(toast)
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .glassSurface(cornerRadius: 14, tint: Palette.mint, tintStrength: 0.08, elevated: true)
                .padding(.bottom, 22)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.snappy, value: state.toastMessage)
        .padding(.top, 26)
        .background(WindowChrome())
        .preferredColorScheme(snapshotScheme)
        .ignoresSafeArea()
        .frame(minWidth: 1000, minHeight: 680)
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
        .onReceive(NotificationCenter.default.publisher(for: .selectTab)) { note in
            guard let raw = note.object as? String else { return }
            if raw == "tethering" {
                withAnimation(Motion.morph) { tab = .connections }
            } else if let next = Tab(rawValue: raw) {
                withAnimation(Motion.morph) { tab = next }
            }
        }
        .onDrop(of: [.url, .plainText], isTargeted: $isDropTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
                    Task { @MainActor in
                        state.addDownload(url: url)
                        withAnimation(Motion.morph) { tab = .downloads }
                    }
                }
            }
            return true
        }
    }

    private var subtitle: String {
        switch tab {
        case .overview: return "Every connection, working as one."
        case .connections: return "Live flows, sticky rules, and USB tethering setup."
        case .downloads: return "Dynamic chunking with work stealing across adapters."
        case .history: return "Completed downloads with integrity checks."
        case .diagnostics: return "Latency, jitter, captive portals, DNS, and public IP."
        case .extensionPack: return "Send browser downloads straight into Netwich."
        case .settings: return "Network, DNS-over-HTTPS, speed caps, and data limits."
        }
    }

    @ViewBuilder
    private var headerActions: some View {
        HStack(spacing: 8) {
            if let port = state.browserBridgePort {
                StatusPill(text: "Bridge \(port)", color: Palette.mint)
            }
            StatusPill(
                text: state.isOn ? state.mode.shortTitle : (state.isLocalProxyRunning ? "Proxy :\(String(state.localProxyPort))" : "Offline"),
                color: state.isOn ? Palette.accent : (state.isLocalProxyRunning ? Palette.cyan : .secondary),
                pulsing: state.isOn
            )
            Button {
                showNewDownload = true
            } label: {
                Label("New Download", systemImage: "plus")
            }
            .buttonStyle(GlassButtonStyle(tint: Palette.accent, isProminent: true))
            .help("Add a download (Cmd+N)")
        }
    }

    private var dropOverlay: some View {
        ZStack {
            Color.black.opacity(0.32)
            VStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.dotted")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Palette.accent)
                Text("Drop a link to download")
                    .font(.system(size: 15, weight: .semibold))
                Text("Netwich splits it across every active adapter.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .padding(30)
            .glassSurface(cornerRadius: 22, tint: Palette.accent, tintStrength: 0.08)
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    /// Headless UI capture mode for verifying every tab in both Dark and Light appearance.
    private func captureSnapshots(to dir: String) async {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        guard let window = NSApplication.shared.windows.first else { return }
        let pages: [Tab] = [.overview, .connections, .downloads, .diagnostics, .extensionPack, .settings]

        for targetScheme in [ColorScheme.dark, ColorScheme.light] {
            snapshotScheme = targetScheme
            window.appearance = NSAppearance(named: targetScheme == .dark ? .darkAqua : .aqua)
            let suffix = targetScheme == .dark ? "dark" : "light"
            for page in pages {
                tab = page
                try? await Task.sleep(nanoseconds: 500_000_000)
                window.displayIfNeeded()
                guard let contentView = window.contentView else { continue }
                if let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
                    contentView.cacheDisplay(in: contentView.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        let out = URL(fileURLWithPath: dir).appendingPathComponent("\(page.rawValue)-\(suffix).png")
                        try? png.write(to: out)
                    }
                }
            }
        }
        state.cleanupOnQuit()
        NSApplication.shared.terminate(nil)
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    @Binding var tab: RootView.Tab
    var onSetup: () -> Void
    @Namespace private var pill

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brand
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 20)

            VStack(spacing: 2) {
                ForEach(RootView.Tab.allCases) { item in
                    navItem(item)
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 12)

            SetupSummaryCard(state: state, action: onSetup)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            HStack(spacing: 8) {
                Circle()
                    .fill(state.isOn ? Palette.readable(Palette.mint, scheme: scheme) : Color.secondary.opacity(0.45))
                    .frame(width: 6, height: 6)
                Text(state.isOn ? "System proxy on" : "Downloads ready")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { state.isOn },
                    set: { newValue in Task { await state.setOn(newValue) } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(state.phase == .activating)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 8)

            HStack {
                Text("Netwich \(BrowserBridgeServer.appVersion)")
                    .microLabel(Color.secondary.opacity(0.6))
                Spacer()
                Button {
                    state.copyProxyCommand()
                } label: {
                    Image(systemName: "terminal")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Copy terminal proxy export command (Cmd+Shift+C)")
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)
        }
    }

    private var brand: some View {
        HStack(spacing: 10) {
            NetwichBrand.appIcon(size: 30)
                .shadow(color: Palette.accent.opacity(0.32), radius: 8, y: 3)

            VStack(alignment: .leading, spacing: 0) {
                Text("Netwich")
                    .font(.system(size: 14, weight: .semibold))
                Text("Stack your connections")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func badgeCount(for item: RootView.Tab) -> Int {
        switch item {
        case .connections: return state.activeConnectionsCount
        case .downloads: return state.activeDownloadsCount
        case .history: return state.completedDownloadsCount
        case .settings: return state.setup.blockingCount
        default: return 0
        }
    }

    private func navItem(_ item: RootView.Tab) -> some View {
        let selected = tab == item
        let badge = badgeCount(for: item)
        let accentColor = Palette.readable(Palette.accent, scheme: scheme)

        return Button {
            withAnimation(Motion.morph) { tab = item }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(width: 18)
                    .foregroundStyle(selected ? accentColor : Color.secondary)

                Text(item.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))

                Spacer(minLength: 4)

                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 10, weight: .bold))
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(selected ? Palette.accent.opacity(0.20) : Palette.subtleTrack(scheme)))
                        .foregroundStyle(selected ? accentColor : Color.secondary)
                }
            }
            .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.68))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(scheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.75))
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Palette.cardBorder(scheme, opacity: 0.12), lineWidth: 0.7)
                        }
                        .matchedGeometryEffect(id: "nav.pill", in: pill)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct SetupSummaryCard: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    var action: () -> Void

    var body: some View {
        let needsAttention = state.setup.blockingCount
        let color = needsAttention > 0 ? Palette.amber : Palette.mint
        let fg = Palette.readable(color, scheme: scheme)
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(color.opacity(0.16))
                        .frame(width: 26, height: 26)
                    Image(systemName: needsAttention > 0 ? "wrench.and.screwdriver.fill" : "checkmark.shield.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(fg)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(needsAttention > 0 ? "Setup check" : "All set")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                    Text(needsAttention > 0 ? "\(needsAttention) item\(needsAttention == 1 ? "" : "s") to review" : "Ready for fast downloads")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.cardFill(scheme)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.cardBorder(scheme, opacity: 0.09), lineWidth: 0.7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Page Header

private struct PageHeader<Actions: View>: View {
    var title: String
    var subtitle: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 19, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            actions
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }
}

// MARK: - Overview Page

private struct OverviewPage: View {
    @Bindable var state: AppState
    var onNewDownload: () -> Void
    var onOpenDownloads: () -> Void
    var onOpenConnections: () -> Void
    @State private var appeared = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                HeroPanel(state: state)
                    .appear(0, appeared)
                MetricStrip(state: state)
                    .appear(1, appeared)
                AdaptersCard(state: state, onOpenConnections: onOpenConnections)
                    .appear(2, appeared)
                BenchmarkCard(state: state)
                    .appear(3, appeared)
                if state.activeDownloadsCount > 0 {
                    ActiveDownloadsCard(state: state, onOpenDownloads: onOpenDownloads)
                        .appear(4, appeared)
                } else {
                    QuickStartCard(state: state, onNewDownload: onNewDownload)
                        .appear(4, appeared)
                }
            }
            .padding(20)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            withAnimation(Motion.gentle) { appeared = true }
        }
    }
}

private struct HeroPanel: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    @Namespace private var modePill

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 7) {
                        StatusPill(
                            text: state.isOn ? "Aggregating" : "Zero-Admin Ready",
                            color: state.isOn ? Palette.mint : Palette.cyan,
                            pulsing: state.isOn
                        )
                        StatusPill(text: "\(state.enabledLinkCount) link\(state.enabledLinkCount == 1 ? "" : "s")", color: Palette.accent)
                        if state.dnsProvider != .system {
                            StatusPill(text: "DoH \(state.dnsProvider.shortTitle)", color: Palette.violet, showsDot: false)
                        }
                    }

                    Text(ByteFormat.rate(state.currentDownloadSpeedBytesPerSec))
                        .font(.system(size: 38, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())

                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                PowerControl(state: state)
            }

            // One-click routing mode bar
            HStack(spacing: 4) {
                ForEach(AggregationMode.allCases) { item in
                    let active = state.mode == item
                    Button {
                        withAnimation(Motion.snappy) { state.mode = item }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.symbolName)
                                .font(.system(size: 10, weight: .semibold))
                            Text(item.title)
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? Color.primary : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5.5)
                        .frame(maxWidth: .infinity)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(scheme == .dark ? Color.white.opacity(0.12) : Color.white.opacity(0.92))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Palette.cardBorder(scheme, opacity: 0.14), lineWidth: 0.7)
                                    }
                                    .matchedGeometryEffect(id: "mode.pill", in: modePill)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(item.detail)
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.cardFill(scheme)))

            Sparkline(
                values: state.speedHistory,
                secondary: state.uploadHistory,
                tint: Palette.accent,
                secondaryTint: Palette.mint
            )
            .frame(height: 68)
            .overlay {
                if state.speedHistory.allSatisfy({ $0 <= 1 }) {
                    Text("Live throughput appears as traffic flows")
                        .microLabel(Color.secondary.opacity(0.55))
                }
            }

            HStack(spacing: 14) {
                legend(color: Palette.accent, text: "Download")
                legend(color: Palette.mint, text: "Upload")
                if state.peakSpeedBytesPerSec > 1000 {
                    Text("Peak \(ByteFormat.rate(state.peakSpeedBytesPerSec))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("last 60 seconds")
                    .microLabel(Color.secondary.opacity(0.7))
            }
        }
        .padding(18)
        .glassSurface(cornerRadius: 20, tint: Palette.accent, tintStrength: state.isOn ? 0.055 : 0)
    }

    private var subtitle: String {
        if case .activating = state.phase { return "Updating macOS network settings..." }
        return state.mode.detail
    }

    private func legend(color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 12, height: 2.5)
            Text(text).font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }
}

private struct PowerControl: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var state: AppState
    @State private var spin = false

    var body: some View {
        Button {
            Task { await state.setOn(!state.isOn) }
        } label: {
            ZStack {
                Circle().fill(scheme == .dark ? Color(red: 0.10, green: 0.12, blue: 0.19) : Color.white)

                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: state.isOn
                                ? [Palette.accent, Palette.mint.opacity(0.7)]
                                : [Palette.cardBorder(scheme, opacity: 0.22), Palette.cardBorder(scheme, opacity: 0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.2
                    )

                if state.isOn && !reduceMotion {
                    Circle()
                        .trim(from: 0, to: 0.18)
                        .stroke(Palette.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(spin ? 360 : 0))
                        .animation(.linear(duration: 6).repeatForever(autoreverses: false), value: spin)
                        .padding(7)
                }

                if state.phase == .activating {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: state.isOn ? "pause.fill" : "power")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(state.isOn ? Palette.readable(Palette.accent, scheme: scheme) : Color.primary.opacity(0.8))
                }
            }
            .frame(width: 82, height: 82)
            .shadow(color: state.isOn ? Palette.accent.opacity(0.30) : Color.black.opacity(scheme == .dark ? 0.15 : 0.06), radius: 9, y: 3)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(state.phase == .activating)
        .help(state.isOn ? "Pause system-wide aggregation (Cmd+Shift+A)" : "Enable system-wide aggregation (Cmd+Shift+A)")
        .onAppear { spin = true }
    }
}

private struct MetricStrip: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState

    var body: some View {
        HStack(spacing: 0) {
            MetricBlock(
                label: "Download",
                value: ByteFormat.rate(state.currentDownloadSpeedBytesPerSec),
                caption: "live",
                icon: "arrow.down",
                tint: Palette.accent
            )
            divider
            MetricBlock(
                label: "Upload",
                value: ByteFormat.rate(state.currentUploadSpeedBytesPerSec),
                caption: "live",
                icon: "arrow.up",
                tint: Palette.mint
            )
            divider
            MetricBlock(
                label: "Sockets",
                value: "\(state.activeConnectionsCount)",
                caption: state.blockedConnectionsCount > 0 ? "\(state.blockedConnectionsCount) blocked" : "open flows",
                icon: "point.3.filled.connected.trianglepath.dotted",
                tint: Palette.violet
            )
            divider
            MetricBlock(
                label: "Today",
                value: ByteFormat.size(Int64(state.totalBytesRoutedToday)),
                caption: state.meteredLinkCount > 0 ? "\(state.meteredLinkCount) metered" : "routed",
                icon: "calendar",
                tint: Palette.cyan
            )
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 18)
        .glassSurface(cornerRadius: 16, elevated: false)
    }

    private var divider: some View {
        Rectangle()
            .fill(Palette.cardBorder(scheme, opacity: 0.08))
            .frame(width: 1, height: 34)
            .padding(.horizontal, 14)
    }
}

// MARK: - Adapters

private struct AdaptersCard: View {
    @Bindable var state: AppState
    var onOpenConnections: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            CardHeader(
                title: "Connections",
                subtitle: "Real-time throughput, latency, role, and daily data caps",
                icon: "network"
            ) {
                HStack(spacing: 6) {
                    if state.enabledLinkCount > 1 {
                        StatusPill(text: "\(state.enabledLinkCount) stacked", color: Palette.mint)
                    } else {
                        Button("Add phone tether") { onOpenConnections() }
                            .buttonStyle(GlassButtonStyle(tint: Palette.amber))
                    }
                }
            }

            if state.linkRows.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No connections found").font(.system(size: 12.5, weight: .semibold))
                        Text("Join Wi-Fi, plug in Ethernet, or enable USB tethering on your phone.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
            } else {
                VStack(spacing: 7) {
                    ForEach(state.linkRows) { link in
                        AdapterRow(state: state, link: link)
                    }
                }
            }
        }
        .padding(16)
        .glassSurface(cornerRadius: 18)
    }
}

private struct AdapterRow: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    var link: LinkRow

    var body: some View {
        let tint = Palette.forKind(link.kind)
        let readableTint = Palette.readable(tint, scheme: scheme)
        let totalSpeed = max(1, state.linkRows.reduce(0.0) { $0 + $1.downBytesPerSecond })
        let share = link.downBytesPerSecond / totalSpeed

        VStack(spacing: 7) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(tint.opacity(link.enabled ? 0.15 : 0.06))
                        .frame(width: 32, height: 32)
                    Image(systemName: link.kind.symbolName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(link.enabled ? readableTint : Color.secondary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(link.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(link.subtitle)
                            .microLabel(Color.secondary.opacity(0.8))
                        StatusPill(text: link.healthLabel, color: healthColor)
                        if link.isMetered {
                            StatusPill(text: link.dailyCapMB > 0 ? "Cap \(link.dailyCapMB)MB" : "Metered", color: Palette.amber, showsDot: false)
                        }
                    }

                    HStack(spacing: 8) {
                        MeterBar(fraction: share, tint: tint, height: 3.5)
                            .frame(width: 96)
                        Text(ByteFormat.rate(link.downBytesPerSecond))
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text("RTT \(ByteFormat.rtt(link.rttMs))")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 1) {
                    Text(ByteFormat.size(Int64(link.todayBytes)))
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text("\(link.flows) flow\(link.flows == 1 ? "" : "s")")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary.opacity(0.75))
                }
                .frame(width: 74, alignment: .trailing)

                Menu {
                    ForEach(LinkRole.allCases) { r in
                        Button {
                            state.setRole(link.id, r)
                        } label: {
                            if link.role == r {
                                Label("\(r.title) - \(r.summary)", systemImage: "checkmark")
                            } else {
                                Text("\(r.title) - \(r.summary)")
                            }
                        }
                    }
                } label: {
                    Text(link.role.title)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Palette.subtleTrack(scheme)))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Role in Failover and Stack modes")

                Menu {
                    Button("Automatic (measured)") { state.setWeight(link.id, mbps: nil) }
                    Divider()
                    Button("Priority (100 Mbps)") { state.setWeight(link.id, mbps: 100) }
                    Button("Balanced (50 Mbps)") { state.setWeight(link.id, mbps: 50) }
                    Button("Light (10 Mbps)") { state.setWeight(link.id, mbps: 10) }
                } label: {
                    Text(state.manualWeights[link.name] != nil ? "\(Int(state.manualWeights[link.name] ?? 0))M" : "Auto")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Palette.subtleTrack(scheme)))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Scheduling weight for this adapter")

                Toggle("", isOn: Binding(
                    get: { link.enabled },
                    set: { state.setLink(link.id, enabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            }

            if let capFrac = link.capFraction {
                HStack(spacing: 8) {
                    Text("Daily cap")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                    MeterBar(fraction: capFrac, tint: capFrac >= 0.9 ? Palette.rose : Palette.amber, height: 4)
                    Text("\(Int(capFrac * 100))%")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(capFrac >= 0.9 ? Palette.readable(Palette.rose, scheme: scheme) : .secondary)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.cardFill(scheme)))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(link.enabled ? tint.opacity(0.20) : Palette.cardBorder(scheme, opacity: 0.06), lineWidth: 0.75)
        )
        .opacity(link.enabled ? 1 : 0.62)
    }

    private var healthColor: Color {
        if !link.enabled || link.role == .disabled { return .secondary }
        if link.isCapped { return Palette.rose }
        switch link.tier {
        case .up: return link.role == .backup ? Palette.amber : (link.isLive ? Palette.mint : Palette.accent)
        case .degraded: return Palette.amber
        case .down: return Palette.rose
        }
    }
}

// MARK: - Benchmark

private struct BenchmarkCard: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(
                title: "Speed check",
                subtitle: "Compares your fastest single link with all links combined",
                icon: "speedometer"
            ) {
                if case .completed(let result) = state.benchmarkPhase {
                    StatusPill(
                        text: result.isAccelerated ? "+\(Int(result.speedGainPercent))%" : "measured",
                        color: result.isAccelerated ? Palette.mint : .secondary
                    )
                }
            }

            switch state.benchmarkPhase {
            case .idle:
                HStack(spacing: 12) {
                    Text("Downloads ~8 MB per adapter (uses mobile data on a tether). Single-tab web tests only use one TCP flow; parallel downloads stack both.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Run test") {
                        Task { await state.runBenchmark() }
                    }
                    .buttonStyle(GlassButtonStyle(tint: Palette.accent))
                }
            case .running(let stage, let progress, _):
                VStack(alignment: .leading, spacing: 8) {
                    Text(stage).font(.system(size: 11.5, weight: .medium))
                    ProgressView(value: max(0.02, progress))
                        .progressViewStyle(.linear)
                        .tint(Palette.accent)
                }
            case .completed(let result):
                VStack(alignment: .leading, spacing: 9) {
                    bar(label: "Best single link", value: result.bestSingleSpeed, peak: peak(result), tint: Palette.cyan, emphasized: false)
                    bar(label: "Combined total", value: result.combinedSpeed, peak: peak(result), tint: Palette.mint, emphasized: true)
                    HStack {
                        Text(result.isAccelerated
                             ? "Stacking added \(Int(result.speedGainPercent))% over your fastest single connection."
                             : "Links measured cleanly. Real speedup depends on server per-connection limits.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Test again") {
                            state.resetBenchmark()
                            Task { await state.runBenchmark() }
                        }
                        .buttonStyle(GlassButtonStyle(tint: Palette.accent))
                    }
                }
            case .failed(let message):
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.readable(Palette.amber, scheme: scheme))
                    Text(message).font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Dismiss") { state.resetBenchmark() }
                        .buttonStyle(GlassButtonStyle())
                }
            }
        }
        .padding(16)
        .glassSurface(cornerRadius: 18)
    }

    private func peak(_ result: BenchmarkResult) -> Double {
        max(1, result.combinedSpeed, result.bestSingleSpeed)
    }

    private func bar(label: String, value: Double, peak: Double, tint: Color, emphasized: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.system(size: 10.5, weight: emphasized ? .semibold : .regular))
                    .foregroundStyle(emphasized ? Color.primary : Color.secondary)
                Spacer()
                Text(value > 0 ? ByteFormat.rate(value) : "not reached")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(value > 0 ? Palette.readable(tint, scheme: scheme) : Color.secondary)
            }
            MeterBar(fraction: value / peak, tint: tint, height: emphasized ? 6 : 4)
        }
    }
}

private struct ActiveDownloadsCard: View {
    @Bindable var state: AppState
    var onOpenDownloads: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            CardHeader(title: "In progress", subtitle: nil, icon: "arrow.down.circle") {
                Button("See all", action: onOpenDownloads)
                    .buttonStyle(GlassButtonStyle())
            }
            ForEach(state.downloads.filter { $0.status != .completed }.prefix(3)) { item in
                DownloadCard(state: state, item: item)
            }
        }
        .padding(16)
        .glassSurface(cornerRadius: 18)
    }
}

private struct QuickStartCard: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    var onNewDownload: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Palette.accent.opacity(0.14))
                    .frame(width: 44, height: 44)
                Image(systemName: "bolt.horizontal.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.readable(Palette.accent, scheme: scheme))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Ready for high-speed downloads")
                    .font(.system(size: 13, weight: .semibold))
                Text("Multi-link chunking works with zero admin prompts. Paste a link, drop one here, or send it from your browser.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button {
                onNewDownload()
            } label: {
                Label("New Download", systemImage: "plus")
            }
            .buttonStyle(GlassButtonStyle(tint: Palette.accent, isProminent: true))
        }
        .padding(16)
        .glassSurface(cornerRadius: 18, elevated: false)
    }
}
