import AppKit
import MergeKit
import SwiftUI

// MARK: - Responsive Shell Layout

struct ShellLayout: Equatable {
    let showsSidebar: Bool
    let panelWidth: CGFloat

    init(width: CGFloat, flowsOpen: Bool) {
        showsSidebar = width >= 860
        panelWidth = min(max(width * 0.30, 300), 420)
    }
}

// MARK: - Slim Obsidian Navigation Rail

struct AppSidebar: View {
    @Bindable var state: AppState
    @Binding var tab: RootView.Tab
    @Binding var flowsOpen: Bool
    var onSetup: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: TrafficLights.clearance + 4)

            Button {
                withAnimation(Motion.route) { tab = .overview }
            } label: {
                NetwichBrand.mark(size: 20, isDarkSurface: true)
                    .frame(width: 38, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle(scale: 0.90))
            .help("Netwich Overview (Cmd+1)")
            .padding(.bottom, 12)

            VStack(spacing: 4) {
                ForEach(RootView.Tab.sidebarPrimary) { item in
                    SidebarTabButton(
                        item: item,
                        isSelected: tab == item,
                        badge: badgeCount(for: item)
                    ) {
                        withAnimation(Motion.route) { tab = item }
                    }
                }
            }

            Spacer(minLength: 16)

            Capsule()
                .fill(Theme.hairline)
                .frame(width: 24, height: 1)
                .padding(.bottom, 10)

            VStack(spacing: 4) {
                SidebarUtilityButton(
                    icon: "arrow.left.arrow.right",
                    isActive: flowsOpen,
                    dotColor: state.activeFlows.isEmpty ? nil : Palette.mint,
                    help: "Live Flows Panel (Cmd+L)"
                ) {
                    withAnimation(Motion.panel) { flowsOpen.toggle() }
                }

                if state.setup.blockingCount > 0 {
                    SidebarUtilityButton(
                        icon: "checkmark.shield",
                        isActive: false,
                        dotColor: Palette.amber,
                        help: "Setup checks (\(state.setup.blockingCount) to review)",
                        action: onSetup
                    )
                }

                SidebarTabButton(
                    item: .settings,
                    isSelected: tab == .settings,
                    badge: 0
                ) {
                    withAnimation(Motion.route) { tab = .settings }
                }
            }
            .padding(.bottom, 14)
        }
        .frame(width: Theme.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.hairline).frame(width: 1)
        }
    }

    private func badgeCount(for item: RootView.Tab) -> Int {
        switch item {
        case .downloads: return state.activeDownloadsCount
        case .diagnostics: return state.diagnostics.filter { !$0.isHealthy }.count
        default: return 0
        }
    }
}

private struct SidebarTabButton: View {
    let item: RootView.Tab
    let isSelected: Bool
    let badge: Int
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: isSelected ? item.filledIcon : item.icon)
                    .font(.system(size: 15, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.white : Color.white.opacity(isHovered ? 0.92 : 0.56))
                    .frame(width: 38, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(isSelected ? Theme.selected : (isHovered ? Theme.hover : .clear))
                    )

                if badge > 0 {
                    Circle()
                        .fill(item == .diagnostics ? Palette.amber : Palette.accent)
                        .frame(width: 7, height: 7)
                        .overlay(Circle().strokeBorder(Theme.sidebar, lineWidth: 1.5))
                        .offset(x: -5, y: 5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .onHover { isHovered = $0 }
        .help("\(item.title)\(item.shortcutHint)")
        .accessibilityLabel(item.title)
        .animation(Motion.fade, value: isSelected)
    }
}

private struct SidebarUtilityButton: View {
    let icon: String
    let isActive: Bool
    var dotColor: Color? = nil
    let help: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? Color.white : Color.white.opacity(isHovered ? 0.92 : 0.56))
                    .frame(width: 38, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(isActive ? Theme.selected : (isHovered ? Theme.hover : .clear))
                    )

                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                        .overlay(Circle().strokeBorder(Theme.sidebar, lineWidth: 1.5))
                        .offset(x: -5, y: 5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
        .animation(Motion.fade, value: isActive)
    }
}

// MARK: - Narrow Window Top Navigation Strip

struct CompactTopNav: View {
    @Bindable var state: AppState
    @Binding var tab: RootView.Tab
    @Binding var flowsOpen: Bool

    var body: some View {
        HStack(spacing: 4) {
            ForEach(RootView.Tab.allCases) { item in
                let selected = tab == item
                Button {
                    withAnimation(Motion.route) { tab = item }
                } label: {
                    Image(systemName: selected ? item.filledIcon : item.icon)
                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.black : Color.white.opacity(0.76))
                        .frame(width: 28, height: 22)
                        .background(Capsule().fill(selected ? Color.white : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressableStyle(scale: 0.92))
                .help(item.title)
                .accessibilityLabel(item.title)
            }

            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 1, height: 14)
                .padding(.horizontal, 2)

            Button {
                withAnimation(Motion.panel) { flowsOpen.toggle() }
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(flowsOpen ? Color.white : Color.white.opacity(0.72))
                    .frame(width: 26, height: 22)
                    .background(Capsule().fill(flowsOpen ? Theme.selected : .clear))
                    .contentShape(Capsule())
            }
            .buttonStyle(PressableStyle(scale: 0.92))
            .help("Live Flows Panel (Cmd+L)")
            .accessibilityLabel("Toggle Live Flows Panel")
        }
        .padding(.horizontal, 5)
        .frame(height: 30)
        .glassPill(tint: 0.58)
    }
}

// MARK: - Slide-out Live Flows Drawer

struct LiveFlowsPanel: View {
    @Bindable var state: AppState
    var onClose: () -> Void
    @State private var query = ""

    private var filteredFlows: [ActiveFlowInfo] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return state.activeFlows }
        return state.activeFlows.filter {
            $0.host.localizedCaseInsensitiveContains(q)
                || $0.link.localizedCaseInsensitiveContains(q)
                || ($0.matchedRule?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Live Flows")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    Text("\(state.activeFlows.count) open · 127.0.0.1:\(String(state.localProxyPort))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                BarButton(systemImage: "terminal", size: 28, iconSize: 11, help: "Copy proxy export command") {
                    state.copyProxyCommand()
                }
                BarButton(systemImage: "xmark", size: 28, iconSize: 11, help: "Close panel", action: onClose)
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 12)

            if !state.activeFlows.isEmpty {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                    TextField("Filter host or link", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.white)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(Capsule().fill(Color.white.opacity(0.07)))
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }

            Rectangle().fill(Theme.hairline).frame(height: 1)

            if state.activeFlows.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(Theme.tertiaryText)
                    Text("No active flows")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Start stacking, queue a download, or route a command through socks5h://127.0.0.1:\(String(state.localProxyPort)).")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    CapsuleButton(title: "Copy proxy export", leadingImage: "doc.on.doc") {
                        state.copyProxyCommand()
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 2) {
                        ForEach(filteredFlows) { flow in
                            FlowRowCompact(flow: flow)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .padding(.bottom, Theme.bottomRoom)
                }
                .scrollIndicators(.never)
            }
        }
        .frame(maxHeight: .infinity)
        .background(Theme.panel)
        .overlay(alignment: .leading) {
            Rectangle().fill(Theme.hairline).frame(width: 1)
        }
    }
}

struct FlowRowCompact: View {
    let flow: ActiveFlowInfo
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            Text(flow.proto)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.07)))
                .frame(width: 52, alignment: .center)

            VStack(alignment: .leading, spacing: 1.5) {
                Text("\(flow.host):\(String(flow.port))")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(flow.matchedRule.map { "\(flow.link) · \($0)" } ?? flow.link)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text(ByteFormat.size(Int64(flow.rxBytes)))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(.horizontal, 10)
        .frame(height: 46)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isHovered ? Theme.hover : .clear))
        .onHover { isHovered = $0 }
    }
}
