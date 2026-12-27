import AppKit
import MergeKit
import SwiftUI

// MARK: - Core Design Tokens (OLED Black + Frosted Liquid Glass)

enum Theme {
    static let background = Color.black
    static let sidebar = Color(white: 0.03)
    static let surface = Color(white: 0.12)
    static let panel = Color(white: 0.085)
    static let elevated = Color(white: 0.105)
    static let placeholder = Color(white: 0.15)
    static let hover = Color.white.opacity(0.07)
    static let selected = Color.white.opacity(0.13)
    static let secondaryText = Color.white.opacity(0.58)
    static let tertiaryText = Color.white.opacity(0.36)
    static let hairline = Color.white.opacity(0.08)
    static let gutter: CGFloat = 28
    static let sidebarWidth: CGFloat = 70
    static let bottomRoom: CGFloat = 32
}

// Semantic tones used sparingly on dots, activity indicators, artwork, and Ambient pools.
enum Palette {
    static let accent = Color(red: 0.36, green: 0.58, blue: 1.00)
    static let mint = Color(red: 0.22, green: 0.84, blue: 0.62)
    static let amber = Color(red: 0.98, green: 0.68, blue: 0.28)
    static let rose = Color(red: 0.98, green: 0.38, blue: 0.48)
    static let violet = Color(red: 0.62, green: 0.44, blue: 0.98)
    static let cyan = Color(red: 0.24, green: 0.78, blue: 0.94)

    static func forKind(_ kind: LinkKind) -> Color {
        switch kind {
        case .wifi: return accent
        case .wired: return mint
        case .cellular: return amber
        case .other: return violet
        }
    }

    static func gradientForKind(_ kind: LinkKind) -> [Color] {
        switch kind {
        case .wifi:
            return [Color(red: 0.11, green: 0.22, blue: 0.48), Color(red: 0.07, green: 0.40, blue: 0.52)]
        case .wired:
            return [Color(red: 0.06, green: 0.30, blue: 0.24), Color(red: 0.10, green: 0.48, blue: 0.38)]
        case .cellular:
            return [Color(red: 0.36, green: 0.18, blue: 0.08), Color(red: 0.62, green: 0.34, blue: 0.10)]
        case .other:
            return [Color(red: 0.22, green: 0.13, blue: 0.38), Color(red: 0.36, green: 0.20, blue: 0.56)]
        }
    }

    static func forStatus(_ status: DownloadStatus) -> Color {
        switch status {
        case .completed: return mint
        case .downloading: return accent
        case .paused: return amber
        case .probing: return cyan
        case .queued: return Color.white.opacity(0.50)
        case .failed: return rose
        }
    }

    // Preserved helper for compact call sites; UI is now dark OLED first.
    static func readable(_ base: Color, scheme: ColorScheme = .dark) -> Color { base }
}

// MARK: - Ambient 4-Tone Shader Palettes

struct AmbientPalette: Hashable, Sendable {
    let tones: [SIMD3<Double>]

    var colors: [Color] { tones.map { Color(red: $0.x, green: $0.y, blue: $0.z) } }
    func tone(_ index: Int) -> Color { colors[index % colors.count] }

    static let idle = AmbientPalette(tones: [
        SIMD3(0.06, 0.07, 0.10),
        SIMD3(0.14, 0.16, 0.22),
        SIMD3(0.11, 0.14, 0.19),
        SIMD3(0.09, 0.10, 0.14)
    ])

    static let stack = AmbientPalette(tones: [
        SIMD3(0.07, 0.10, 0.22),
        SIMD3(0.14, 0.28, 0.54),
        SIMD3(0.09, 0.42, 0.40),
        SIMD3(0.20, 0.18, 0.44)
    ])

    static let failover = AmbientPalette(tones: [
        SIMD3(0.14, 0.09, 0.06),
        SIMD3(0.46, 0.26, 0.12),
        SIMD3(0.10, 0.34, 0.26),
        SIMD3(0.28, 0.18, 0.10)
    ])

    static let sticky = AmbientPalette(tones: [
        SIMD3(0.11, 0.08, 0.19),
        SIMD3(0.32, 0.20, 0.52),
        SIMD3(0.12, 0.26, 0.44),
        SIMD3(0.20, 0.14, 0.36)
    ])

    static let dataSaver = AmbientPalette(tones: [
        SIMD3(0.06, 0.12, 0.09),
        SIMD3(0.12, 0.36, 0.26),
        SIMD3(0.22, 0.38, 0.22),
        SIMD3(0.08, 0.22, 0.20)
    ])

    static let alert = AmbientPalette(tones: [
        SIMD3(0.16, 0.06, 0.08),
        SIMD3(0.48, 0.16, 0.22),
        SIMD3(0.38, 0.22, 0.12),
        SIMD3(0.24, 0.09, 0.14)
    ])

    static func forState(mode: AggregationMode, isActive: Bool, hasError: Bool) -> AmbientPalette {
        if hasError { return .alert }
        guard isActive else { return .idle }
        switch mode {
        case .stack: return .stack
        case .failover: return .failover
        case .sticky: return .sticky
        case .dataSaver: return .dataSaver
        }
    }

    static func heroBackdrop(mode: AggregationMode, isActive: Bool, hasError: Bool) -> AmbientPalette {
        if hasError { return .alert }
        switch mode {
        case .stack:
            return AmbientPalette(tones: [
                SIMD3(0.05, 0.08, 0.19),
                SIMD3(0.11, 0.26, 0.56),
                SIMD3(0.07, 0.36, 0.42),
                SIMD3(0.20, 0.19, 0.48)
            ])
        case .failover: return .failover
        case .sticky: return .sticky
        case .dataSaver: return .dataSaver
        }
    }
}

// MARK: - Brand Assets

enum NetwichBrand {
    static func nsImage(named name: String, template: Bool = false) -> NSImage? {
        if let image = NSImage(named: NSImage.Name(name)) {
            image.isTemplate = template
            if name == "netwichTemplate" {
                image.size = NSSize(width: 18, height: 14)
            }
            return image
        }
        let bundle = Bundle.main
        for ext in ["png", "svg", "tiff", "icns"] {
            if let url = bundle.url(forResource: name, withExtension: ext),
               let image = NSImage(contentsOf: url) {
                image.isTemplate = template
                if name == "netwichTemplate" {
                    image.size = NSSize(width: 18, height: 14)
                }
                return image
            }
        }
        return nil
    }

    @ViewBuilder
    static func appIcon(size: CGFloat) -> some View {
        if let image = nsImage(named: "netwich-app-icon-1024") {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(Theme.surface)
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        }
    }

    @ViewBuilder
    static func mark(size: CGFloat, isDarkSurface: Bool = true) -> some View {
        let name = isDarkSurface ? "netwich-mark-dark-512" : "netwich-mark-512"
        if let image = nsImage(named: name) ?? nsImage(named: "netwich-mark-512") {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "point.3.filled.connected.trianglepath.dotted")
                .font(.system(size: size * 0.8, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
        }
    }

    @ViewBuilder
    static func menuBarIcon(active: Bool) -> some View {
        if let image = nsImage(named: "netwichTemplate", template: true) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 18, height: 14)
                .opacity(active ? 1.0 : 0.65)
        } else {
            Image(systemName: active ? "square.stack.3d.up.fill" : "square.stack.3d.up")
                .font(.system(size: 13, weight: .semibold))
        }
    }
}

// MARK: - Motion Curves

enum Motion {
    static let press = Animation.spring(response: 0.25, dampingFraction: 0.70)
    static let hover = Animation.spring(response: 0.30, dampingFraction: 0.75)
    static let snappy = Animation.spring(response: 0.32, dampingFraction: 0.82)
    static let bar = Animation.spring(response: 0.40, dampingFraction: 0.85)
    static let route = Animation.spring(response: 0.42, dampingFraction: 0.90)
    static let panel = Animation.spring(response: 0.45, dampingFraction: 0.88)
    static let gentle = Animation.spring(response: 0.50, dampingFraction: 0.88)
    static let morph = Animation.spring(response: 0.40, dampingFraction: 0.85)
    static let fade = Animation.easeOut(duration: 0.16)
}

// MARK: - Environment Keys

struct PageVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

struct ShowsSidebarKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var isPageVisible: Bool {
        get { self[PageVisibleKey.self] }
        set { self[PageVisibleKey.self] = newValue }
    }

    var showsSidebar: Bool {
        get { self[ShowsSidebarKey.self] }
        set { self[ShowsSidebarKey.self] = newValue }
    }
}

// MARK: - Frosted Liquid Glass Background

struct GlassBackground<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Double = 0.55

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.tint(.black.opacity(tint * 0.6)), in: shape)
        } else {
            fallbackGlass(content)
        }
        #else
        fallbackGlass(content)
        #endif
    }

    private func fallbackGlass(_ content: Content) -> some View {
        content
            .background(Color(white: 0.09).opacity(tint), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }
}

// Quiet surface card used for secondary forms/sections inside the pure black canvas.
struct DarkPanelSurface: ViewModifier {
    var cornerRadius: CGFloat = 16
    var tint: Color = .clear
    var tintStrength: Double = 0
    var strokeOpacity: Double = 0.08

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                shape.fill(Theme.panel)
                if tintStrength > 0 {
                    shape.fill(tint.opacity(tintStrength))
                }
            }
            .overlay(shape.strokeBorder(Color.white.opacity(strokeOpacity), lineWidth: 0.75))
    }
}

extension View {
    func glassPill(tint: Double = 0.55) -> some View {
        modifier(GlassBackground(shape: Capsule(), tint: tint))
    }

    func glassCard(cornerRadius: CGFloat = 18, tint: Double = 0.55) -> some View {
        modifier(GlassBackground(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), tint: tint))
    }

    func darkPanel(cornerRadius: CGFloat = 16, tint: Color = .clear, tintStrength: Double = 0, strokeOpacity: Double = 0.08) -> some View {
        modifier(DarkPanelSurface(cornerRadius: cornerRadius, tint: tint, tintStrength: tintStrength, strokeOpacity: strokeOpacity))
    }

    // Drop-in alias so existing views read cleanly while using pure obsidian surfaces.
    func glassSurface(
        cornerRadius: CGFloat = 16,
        tint: Color = .clear,
        tintStrength: Double = 0,
        elevated: Bool = true,
        strokeOpacity: Double = 0.08
    ) -> some View {
        modifier(DarkPanelSurface(cornerRadius: cornerRadius, tint: tint, tintStrength: tintStrength, strokeOpacity: strokeOpacity))
    }

    func microLabel(_ color: Color = Theme.tertiaryText) -> some View {
        self
            .font(.system(size: 10, weight: .semibold))
            .tracking(1.1)
            .foregroundStyle(color)
    }

    func appear(_ index: Int, _ appeared: Bool) -> some View {
        modifier(StaggeredAppear(index: index, appeared: appeared))
    }
}

private struct StaggeredAppear: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var index: Int
    var appeared: Bool

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 12)
                .animation(Motion.gentle.delay(Double(index) * 0.04), value: appeared)
        }
    }
}

// MARK: - Ambient & Swimming Metal Shader Backdrops

struct AmbientBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let palette: AmbientPalette
    let animate: Bool

    var body: some View {
        GeometryReader { geometry in
            let small = CGSize(width: max(geometry.size.width / 4, 1), height: max(geometry.size.height / 4, 1))
            let shouldRun = animate && !reduceMotion
            TimelineView(.animation(minimumInterval: 1.0 / 10, paused: !shouldRun)) { context in
                let time = shouldRun ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100) : 12.0
                Rectangle()
                    .frame(width: small.width, height: small.height)
                    .colorEffect(ShaderLibrary.ambient(
                        .float2(small),
                        .float(time),
                        .color(palette.tone(0)),
                        .color(palette.tone(1)),
                        .color(palette.tone(2)),
                        .color(palette.tone(3))
                    ))
                    .scaleEffect(4, anchor: .topLeading)
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Buttons & Signature Controls

struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

struct BarButton: View {
    let systemImage: String
    var size: CGFloat = 30
    var iconSize: CGFloat = 13
    var isActive: Bool = false
    var help: String? = nil
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(isActive ? Color.white : Color.white.opacity(0.82))
                .frame(width: size, height: size)
                .background(Circle().fill(isActive ? Theme.selected : (isHovered ? Theme.hover : .clear)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help ?? "")
    }
}

struct CapsuleButton: View {
    let title: String
    var systemImage: String? = nil
    var leadingImage: String? = nil
    var isSelected: Bool = false
    var prominent: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let leadingImage {
                    Image(systemName: leadingImage).font(.system(size: 10.5, weight: .bold))
                }
                Text(title)
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 10, weight: .bold))
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isSelected || prominent ? Color.black : Color.white)
            .padding(.horizontal, 13)
            .frame(height: 28)
            .background(
                Capsule().fill(
                    isSelected || prominent
                        ? Color.white.opacity(isHovered ? 0.86 : 0.96)
                        : Color.white.opacity(isHovered ? 0.22 : 0.14)
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .onHover { isHovered = $0 }
    }
}

struct GlassButtonStyle: ButtonStyle {
    var tint: Color = .white
    var isProminent: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isProminent ? Color.black : Color.white)
            .padding(.horizontal, 13)
            .frame(height: 28)
            .background {
                Capsule()
                    .fill(isProminent ? Color.white.opacity(configuration.isPressed ? 0.80 : 0.95) : Color.white.opacity(configuration.isPressed ? 0.22 : 0.12))
            }
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

struct IconActionStyle: ButtonStyle {
    var tint: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(tint.opacity(0.90))
            .frame(width: 28, height: 28)
            .background(Circle().fill(Color.white.opacity(configuration.isPressed ? 0.20 : 0.09)))
            .scaleEffect(configuration.isPressed ? 0.91 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

// MARK: - Headings & Live Indicators

struct SectionHeader: View {
    let title: String
    var action: (() -> Void)? = nil

    @State private var isHovered = false

    var body: some View {
        Button {
            action?()
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                if action != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.secondaryText)
                        .offset(x: isHovered ? 2 : 0)
                }
            }
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .onHover { isHovered = $0 }
        .animation(Motion.fade, value: isHovered)
    }
}

struct PageTitle: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 30, weight: .bold))
                .tracking(-0.5)
                .foregroundStyle(.white)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Subtle pulsing dot for live network interfaces and active proxy status.
struct LiveDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var color: Color
    var size: CGFloat = 7
    var pulsing: Bool = false

    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay {
                if pulsing && !reduceMotion {
                    Circle()
                        .stroke(color.opacity(pulse ? 0 : 0.60), lineWidth: 1.2)
                        .scaleEffect(pulse ? 2.4 : 1)
                        .opacity(pulse ? 0 : 1)
                        .animation(.easeOut(duration: 1.6).repeatForever(autoreverses: false), value: pulse)
                }
            }
            .onAppear { pulse = true }
    }
}

struct StatusPill: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var text: String
    var color: Color
    var showsDot: Bool = true
    var pulsing: Bool = false

    @State private var phase = false

    var body: some View {
        HStack(spacing: 5) {
            if showsDot {
                Circle()
                    .fill(color)
                    .frame(width: 5.5, height: 5.5)
                    .overlay {
                        if pulsing && !reduceMotion {
                            Circle()
                                .stroke(color.opacity(phase ? 0 : 0.65), lineWidth: 1.2)
                                .scaleEffect(phase ? 2.4 : 1)
                                .opacity(phase ? 0 : 1)
                                .animation(.easeOut(duration: 1.6).repeatForever(autoreverses: false), value: phase)
                        }
                    }
            }
            Text(text.uppercased())
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.6)
        }
        .foregroundStyle(color == .secondary ? Theme.secondaryText : color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(Color.white.opacity(0.08)))
        .onAppear { phase = true }
    }
}

struct CardHeader<Trailing: View>: View {
    var title: String
    var subtitle: String?
    var icon: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Text(title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension CardHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, icon: String? = nil) {
        self.init(title: title, subtitle: subtitle, icon: icon) { EmptyView() }
    }
}

struct Sparkline: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var values: [Double]
    var secondary: [Double] = []
    var tint: Color = .white
    var secondaryTint: Color = Palette.mint
    var lineWidth: CGFloat = 1.9
    var fills: Bool = true
    var showsGrid: Bool = false

    var body: some View {
        GeometryReader { geo in
            let maxValue = max(1, values.max() ?? 1, secondary.max() ?? 0)
            let primary = normalized(values, peak: maxValue)
            let second = normalized(secondary, peak: maxValue)

            ZStack {
                if showsGrid {
                    VStack(spacing: 0) {
                        Rectangle().fill(Color.white.opacity(0.06)).frame(height: 0.5)
                        Spacer()
                        Rectangle().fill(Color.white.opacity(0.05)).frame(height: 0.5)
                        Spacer()
                        Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
                    }
                    .padding(.vertical, 2)
                }

                if fills {
                    areaPath(primary, in: geo.size)
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.28), tint.opacity(0.01)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }

                if !secondary.isEmpty {
                    smoothed(second, in: geo.size)
                        .stroke(secondaryTint.opacity(0.72), style: StrokeStyle(lineWidth: lineWidth * 0.78, lineCap: .round, lineJoin: .round))
                }

                smoothed(primary, in: geo.size)
                    .stroke(
                        LinearGradient(colors: [tint, tint.opacity(0.72)], startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                    )
            }
            .drawingGroup()
            .animation(reduceMotion ? nil : Motion.fade, value: maxValue)
        }
    }

    private func normalized(_ series: [Double], peak: Double) -> [Double] {
        guard !series.isEmpty else { return [] }
        return series.map { max(0, min(1, $0 / max(peak, 1))) }
    }

    private func points(_ series: [Double], in size: CGSize) -> [CGPoint] {
        guard series.count > 1 else { return [] }
        let stepX = size.width / CGFloat(series.count - 1)
        return series.enumerated().map { index, value in
            CGPoint(x: CGFloat(index) * stepX, y: size.height * (1 - value) * 0.90 + 2)
        }
    }

    private func smoothed(_ series: [Double], in size: CGSize) -> Path {
        let pts = points(series, in: size)
        guard pts.count > 1 else { return Path() }

        var path = Path()
        path.move(to: pts[0])
        for index in 1..<pts.count {
            let previous = pts[index - 1]
            let current = pts[index]
            let midX = (previous.x + current.x) / 2
            path.addCurve(
                to: current,
                control1: CGPoint(x: midX, y: previous.y),
                control2: CGPoint(x: midX, y: current.y)
            )
        }
        return path
    }

    private func areaPath(_ series: [Double], in size: CGSize) -> Path {
        let line = smoothed(series, in: size)
        var area = line
        area.addLine(to: CGPoint(x: size.width, y: size.height))
        area.addLine(to: CGPoint(x: 0, y: size.height))
        area.closeSubpath()
        return area
    }
}

struct MeterBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var fraction: Double
    var tint: Color
    var height: CGFloat = 4
    var animated: Bool = true

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14))
                Capsule()
                    .fill(tint.opacity(0.92))
                    .frame(width: max(height, geo.size.width * CGFloat(max(0, min(1, fraction)))))
                    .animation((animated && !reduceMotion) ? Motion.gentle : nil, value: fraction)
            }
        }
        .frame(height: height)
    }
}

// Clean rounded icon badge for network adapters (Wi-Fi, Ethernet, USB tether).
struct LinkIconBadge: View {
    let kind: LinkKind
    var isEnabled: Bool = true
    var isLive: Bool = false
    var size: CGFloat = 34

    var body: some View {
        let accent = Palette.forKind(kind)
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(accent.opacity(isEnabled ? 0.16 : 0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                        .strokeBorder(accent.opacity(isEnabled ? 0.28 : 0.10), lineWidth: 0.75)
                )
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: kind.symbolName)
                        .font(.system(size: size * 0.43, weight: .semibold))
                        .foregroundStyle(isEnabled ? accent : Theme.tertiaryText)
                }

            if isLive && isEnabled {
                Circle()
                    .fill(Palette.mint)
                    .frame(width: 8, height: 8)
                    .overlay(Circle().strokeBorder(Theme.panel, lineWidth: 1.5))
                    .offset(x: 2, y: 2)
            }
        }
    }
}
