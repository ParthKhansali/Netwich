import AppKit
import MergeKit
import SwiftUI

// MARK: - Adaptive Palette (Dark + Light WCAG-safe)

enum Palette {
    static let accent = Color(red: 0.29, green: 0.49, blue: 1.00)
    static let accentLightText = Color(red: 0.16, green: 0.35, blue: 0.88)
    static let mint = Color(red: 0.18, green: 0.79, blue: 0.59)
    static let mintLightText = Color(red: 0.05, green: 0.55, blue: 0.38)
    static let amber = Color(red: 0.96, green: 0.65, blue: 0.26)
    static let amberLightText = Color(red: 0.72, green: 0.40, blue: 0.0)
    static let rose = Color(red: 0.96, green: 0.36, blue: 0.46)
    static let roseLightText = Color(red: 0.78, green: 0.16, blue: 0.27)
    static let violet = Color(red: 0.60, green: 0.42, blue: 0.98)
    static let cyan = Color(red: 0.22, green: 0.72, blue: 0.90)

    static func forKind(_ kind: LinkKind) -> Color {
        switch kind {
        case .wifi: return accent
        case .wired: return mint
        case .cellular: return amber
        case .other: return violet
        }
    }

    static func forStatus(_ status: DownloadStatus) -> Color {
        switch status {
        case .completed: return mint
        case .downloading: return accent
        case .paused: return amber
        case .probing: return cyan
        case .queued: return .secondary
        case .failed: return rose
        }
    }

    static func readable(_ base: Color, scheme: ColorScheme) -> Color {
        guard scheme == .light else { return base }
        if base == accent { return accentLightText }
        if base == mint { return mintLightText }
        if base == amber { return amberLightText }
        if base == rose { return roseLightText }
        return base
    }

    static func surfaceBase(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.075, green: 0.09, blue: 0.145)
            : Color(red: 1.0, green: 1.0, blue: 1.0)
    }

    static func cardFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.035)
            : Color.black.opacity(0.032)
    }

    static func cardBorder(_ scheme: ColorScheme, opacity: Double = 0.08) -> Color {
        scheme == .dark
            ? Color.white.opacity(opacity)
            : Color.black.opacity(opacity)
    }

    static func subtleTrack(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.08)
    }

    static func backdropBase(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.047, green: 0.055, blue: 0.086)
            : Color(red: 0.945, green: 0.955, blue: 0.98)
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
                    .fill(Palette.accent)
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
                .foregroundStyle(Palette.accent)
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

// MARK: - Motion

enum Motion {
    static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.86)
    static let gentle = Animation.spring(response: 0.46, dampingFraction: 0.90)
    static let fade = Animation.easeOut(duration: 0.20)
    static let morph = Animation.spring(response: 0.38, dampingFraction: 0.84)
}

// MARK: - Adaptive Surface Modifier

struct GlassSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var cornerRadius: CGFloat = 18
    var tint: Color = .clear
    var tintStrength: Double = 0
    var isElevated: Bool = true
    var strokeOpacity: Double = 0.12

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let baseOpacity: Double = reduceTransparency ? 1.0 : (scheme == .dark ? 0.78 : 0.88)

        content
            .background {
                ZStack {
                    shape.fill(Palette.surfaceBase(scheme).opacity(baseOpacity))
                    if !reduceTransparency {
                        shape.fill(
                            LinearGradient(
                                colors: scheme == .dark
                                    ? [Color.white.opacity(0.055), Color.white.opacity(0.01), Color.black.opacity(0.10)]
                                    : [Color.white.opacity(0.65), Color.white.opacity(0.15), Color.black.opacity(0.02)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                    if tintStrength > 0 {
                        shape.fill(tint.opacity(scheme == .dark ? tintStrength : tintStrength * 0.65))
                    }
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [Color.white.opacity(strokeOpacity * 1.4), Color.white.opacity(strokeOpacity * 0.45), Color.white.opacity(strokeOpacity * 0.12)]
                            : [Color.black.opacity(strokeOpacity * 0.8), Color.black.opacity(strokeOpacity * 0.45), Color.black.opacity(strokeOpacity * 0.25)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
            }
            .shadow(
                color: Color.black.opacity(isElevated ? (scheme == .dark ? 0.22 : 0.06) : (scheme == .dark ? 0.08 : 0.03)),
                radius: isElevated ? (scheme == .dark ? 8 : 10) : 3,
                y: isElevated ? 3 : 1
            )
            .clipShape(shape)
    }
}

extension View {
    func glassSurface(
        cornerRadius: CGFloat = 18,
        tint: Color = .clear,
        tintStrength: Double = 0,
        elevated: Bool = true,
        strokeOpacity: Double = 0.12
    ) -> some View {
        modifier(
            GlassSurface(
                cornerRadius: cornerRadius,
                tint: tint,
                tintStrength: tintStrength,
                isElevated: elevated,
                strokeOpacity: strokeOpacity
            )
        )
    }

    func hoverLift(scale: CGFloat = 1.005, lift: CGFloat = 2) -> some View {
        modifier(HoverLift(scale: scale, lift: lift))
    }

    func appear(_ index: Int, _ appeared: Bool) -> some View {
        modifier(StaggeredAppear(index: index, appeared: appeared))
    }

    func microLabel(_ color: Color = .secondary) -> some View {
        self
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(color)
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
                .animation(Motion.gentle.delay(Double(index) * 0.045), value: appeared)
        }
    }
}

private struct HoverLift: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var scale: CGFloat
    var lift: CGFloat
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(!reduceMotion && hovering ? scale : 1)
            .offset(y: !reduceMotion && hovering ? -lift : 0)
            .animation(Motion.snappy, value: hovering)
            .onHover { hovering = $0 }
    }
}

// MARK: - Backdrop (Dark & Light)

struct AuroraBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var isActive: Bool

    var body: some View {
        ZStack {
            Palette.backdropBase(scheme)

            if #available(macOS 15.0, *) {
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: [
                        .init(0, 0), .init(0.5, 0), .init(1, 0),
                        .init(0, 0.5), .init(0.5, 0.5), .init(1, 0.5),
                        .init(0, 1), .init(0.5, 1), .init(1, 1)
                    ],
                    colors: meshColors
                )
                .opacity(scheme == .dark ? 0.95 : 0.72)
                .animation(reduceMotion ? nil : Motion.gentle, value: isActive)
            } else {
                LinearGradient(
                    colors: scheme == .dark
                        ? [Color(red: 0.05, green: 0.06, blue: 0.10), Color(red: 0.08, green: 0.10, blue: 0.18)]
                        : [Color(red: 0.93, green: 0.95, blue: 0.99), Color(red: 0.96, green: 0.97, blue: 0.99)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }

            if scheme == .dark {
                RadialGradient(
                    colors: [.clear, Color.black.opacity(0.40)],
                    center: .center,
                    startRadius: 240,
                    endRadius: 840
                )
            }
        }
        .ignoresSafeArea()
    }

    private var meshColors: [Color] {
        if scheme == .light {
            if isActive {
                return [
                    Color(red: 0.92, green: 0.94, blue: 0.99),
                    Color(red: 0.86, green: 0.91, blue: 1.00),
                    Color(red: 0.90, green: 0.96, blue: 0.96),
                    Color(red: 0.91, green: 0.94, blue: 0.99),
                    Color(red: 0.88, green: 0.93, blue: 0.99),
                    Color(red: 0.91, green: 0.97, blue: 0.95),
                    Color(red: 0.95, green: 0.96, blue: 0.98),
                    Color(red: 0.92, green: 0.94, blue: 0.99),
                    Color(red: 0.94, green: 0.96, blue: 0.98)
                ]
            }
            return [
                Color(red: 0.95, green: 0.96, blue: 0.98),
                Color(red: 0.92, green: 0.94, blue: 0.98),
                Color(red: 0.94, green: 0.96, blue: 0.98),
                Color(red: 0.94, green: 0.95, blue: 0.98),
                Color(red: 0.92, green: 0.93, blue: 0.97),
                Color(red: 0.94, green: 0.96, blue: 0.97),
                Color(red: 0.96, green: 0.96, blue: 0.98),
                Color(red: 0.94, green: 0.95, blue: 0.98),
                Color(red: 0.95, green: 0.96, blue: 0.98)
            ]
        }

        if isActive {
            return [
                Color(red: 0.06, green: 0.07, blue: 0.12),
                Color(red: 0.10, green: 0.13, blue: 0.26),
                Color(red: 0.07, green: 0.11, blue: 0.17),
                Color(red: 0.11, green: 0.15, blue: 0.32),
                Color(red: 0.14, green: 0.19, blue: 0.38),
                Color(red: 0.08, green: 0.13, blue: 0.24),
                Color(red: 0.05, green: 0.07, blue: 0.12),
                Color(red: 0.09, green: 0.13, blue: 0.25),
                Color(red: 0.06, green: 0.08, blue: 0.14)
            ]
        }
        return [
            Color(red: 0.05, green: 0.06, blue: 0.09),
            Color(red: 0.07, green: 0.08, blue: 0.13),
            Color(red: 0.05, green: 0.06, blue: 0.10),
            Color(red: 0.07, green: 0.08, blue: 0.14),
            Color(red: 0.09, green: 0.10, blue: 0.18),
            Color(red: 0.06, green: 0.07, blue: 0.12),
            Color(red: 0.04, green: 0.05, blue: 0.08),
            Color(red: 0.06, green: 0.07, blue: 0.12),
            Color(red: 0.05, green: 0.06, blue: 0.10)
        ]
    }
}

// MARK: - Buttons

struct GlassButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    var tint: Color = Palette.accent
    var isProminent: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isProminent ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        isProminent
                            ? AnyShapeStyle(LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                            : AnyShapeStyle(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isProminent ? Color.white.opacity(0.24) : Palette.cardBorder(scheme, opacity: 0.12),
                        lineWidth: 0.75
                    )
            }
            .shadow(color: isProminent ? tint.opacity(scheme == .dark ? 0.30 : 0.20) : .clear, radius: 8, y: 3)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}

struct IconActionStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    var tint: Color = .primary

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint.opacity(0.88))
            .frame(width: 26, height: 26)
            .background {
                Circle().fill(scheme == .dark
                    ? Color.white.opacity(configuration.isPressed ? 0.18 : 0.08)
                    : Color.black.opacity(configuration.isPressed ? 0.12 : 0.05))
            }
            .overlay {
                Circle().strokeBorder(Palette.cardBorder(scheme, opacity: 0.10), lineWidth: 0.7)
            }
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}

// MARK: - Components

struct StatusPill: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var text: String
    var color: Color
    var showsDot: Bool = true
    var pulsing: Bool = false

    @State private var phase: Bool = false

    var body: some View {
        let fg = Palette.readable(color, scheme: scheme)
        HStack(spacing: 5) {
            if showsDot {
                Circle()
                    .fill(fg)
                    .frame(width: 5.5, height: 5.5)
                    .overlay {
                        if pulsing && !reduceMotion {
                            Circle()
                                .stroke(fg.opacity(phase ? 0 : 0.65), lineWidth: 1.2)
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
        .foregroundStyle(fg)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(color.opacity(scheme == .dark ? 0.14 : 0.12)))
        .overlay(Capsule().strokeBorder(color.opacity(scheme == .dark ? 0.24 : 0.20), lineWidth: 0.6))
        .onAppear { phase = true }
    }
}

struct MetricBlock: View {
    @Environment(\.colorScheme) private var scheme
    var label: String
    var value: String
    var caption: String?
    var icon: String
    var tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Palette.readable(tint, scheme: scheme))
                    .frame(width: 13)
                Text(label.uppercased()).microLabel()
            }

            Text(value)
                .font(.system(size: 21, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(.primary)

            if let caption {
                Text(caption)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CardHeader<Trailing: View>: View {
    @Environment(\.colorScheme) private var scheme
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
                            .foregroundStyle(Palette.readable(Palette.accent, scheme: scheme))
                    }
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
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
    var tint: Color = Palette.accent
    var secondaryTint: Color = Palette.mint
    var lineWidth: CGFloat = 1.9
    var fills: Bool = true

    var body: some View {
        GeometryReader { geo in
            let maxValue = max(1, values.max() ?? 1, secondary.max() ?? 0)
            let primary = normalized(values, peak: maxValue)
            let second = normalized(secondary, peak: maxValue)

            ZStack {
                if fills {
                    areaPath(primary, in: geo.size)
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.36), tint.opacity(0.01)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }

                if !secondary.isEmpty {
                    smoothed(second, in: geo.size)
                        .stroke(secondaryTint.opacity(0.75), style: StrokeStyle(lineWidth: lineWidth * 0.78, lineCap: .round, lineJoin: .round))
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
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var fraction: Double
    var tint: Color
    var height: CGFloat = 4
    var animated: Bool = true

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.subtleTrack(scheme))
                Capsule()
                    .fill(LinearGradient(colors: [tint, tint.opacity(0.60)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, geo.size.width * CGFloat(max(0, min(1, fraction)))))
                    .animation((animated && !reduceMotion) ? Motion.gentle : nil, value: fraction)
            }
        }
        .frame(height: height)
    }
}

// MARK: - Window Chrome

struct WindowChrome: NSViewRepresentable {
    @Environment(\.colorScheme) private var scheme

    final class Coordinator {
        var didConfigure = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard !context.coordinator.didConfigure, let window = view.window else { return }
            context.coordinator.didConfigure = true
            configure(window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let window = nsView.window {
            if !context.coordinator.didConfigure {
                context.coordinator.didConfigure = true
                configure(window)
            }
            window.backgroundColor = scheme == .dark
                ? NSColor(red: 0.047, green: 0.055, blue: 0.086, alpha: 1.0)
                : NSColor(red: 0.945, green: 0.955, blue: 0.98, alpha: 1.0)
        }
    }

    private func configure(_ window: NSWindow) {
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = false
        window.isOpaque = true
        window.hasShadow = true
        window.toolbarStyle = .unifiedCompact
    }
}
