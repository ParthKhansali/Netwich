import AppKit
import ObjectiveC
import SwiftUI

enum TrafficLights {
    static let firstX: CGFloat = 14
    static let spacing: CGFloat = 20
    static let centerY: CGFloat = 20
    static let pillPadding = CGSize(width: 7, height: 6)
    static let clearance: CGFloat = 44
}

@Observable
final class WindowState {
    var isFullScreen = false
    var isVisible = true
    var lightsFrame: CGRect?
}

struct WindowChrome: NSViewRepresentable {
    let state: WindowState
    var keepRunningOnClose: () -> Bool = { true }

    func makeNSView(context: Context) -> ChromeView {
        let view = ChromeView()
        view.state = state
        view.keepRunningOnClose = keepRunningOnClose
        return view
    }

    func updateNSView(_ nsView: ChromeView, context: Context) {
        nsView.keepRunningOnClose = keepRunningOnClose
        nsView.closeProxy?.shouldKeepRunning = keepRunningOnClose
    }

    final class WindowCloseProxy: NSObject, NSWindowDelegate {
        weak var originalDelegate: NSWindowDelegate?
        var shouldKeepRunning: () -> Bool

        init(originalDelegate: NSWindowDelegate?, shouldKeepRunning: @escaping () -> Bool) {
            self.originalDelegate = originalDelegate
            self.shouldKeepRunning = shouldKeepRunning
            super.init()
        }

        override func responds(to aSelector: Selector!) -> Bool {
            if aSelector == #selector(NSWindowDelegate.windowShouldClose(_:)) { return true }
            return super.responds(to: aSelector) || (originalDelegate?.responds(to: aSelector) ?? false)
        }

        override func forwardingTarget(for aSelector: Selector!) -> Any? {
            if aSelector == #selector(NSWindowDelegate.windowShouldClose(_:)) { return nil }
            if let originalDelegate, originalDelegate.responds(to: aSelector) { return originalDelegate }
            return super.forwardingTarget(for: aSelector)
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            if shouldKeepRunning() {
                sender.orderOut(nil)
                NSApplication.shared.setActivationPolicy(.accessory)
                return false
            }
            NSApplication.shared.terminate(nil)
            return true
        }
    }

    private static var proxyKey: UInt8 = 0

    final class ChromeView: NSView {
        var state: WindowState?
        var keepRunningOnClose: () -> Bool = { true }
        var closeProxy: WindowCloseProxy?
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = false
            window.backgroundColor = .black
            window.appearance = NSAppearance(named: .darkAqua)
            window.minSize = NSSize(width: 680, height: 540)
            window.setFrameAutosaveName("NetwichMainWindow")
            if let existing = objc_getAssociatedObject(window, &WindowChrome.proxyKey) as? WindowCloseProxy {
                existing.shouldKeepRunning = keepRunningOnClose
                closeProxy = existing
            } else {
                let proxy = WindowCloseProxy(originalDelegate: window.delegate, shouldKeepRunning: keepRunningOnClose)
                objc_setAssociatedObject(window, &WindowChrome.proxyKey, proxy, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                window.delegate = proxy
                closeProxy = proxy
            }
            placeButtons()

            let names: [Notification.Name] = [
                NSWindow.didResizeNotification,
                NSWindow.didEndLiveResizeNotification,
                NSWindow.didBecomeKeyNotification,
                NSWindow.didResignKeyNotification,
                NSWindow.didExitFullScreenNotification,
                NSWindow.didEnterFullScreenNotification,
                NSWindow.willEnterFullScreenNotification,
                NSWindow.willExitFullScreenNotification,
                NSWindow.didChangeOcclusionStateNotification,
                NSWindow.didMiniaturizeNotification,
                NSWindow.didDeminiaturizeNotification
            ]
            for name in names {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] note in
                    let noteName = note.name
                    MainActor.assumeIsolated { self?.windowChanged(noteName) }
                })
            }
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }

        private func windowChanged(_ name: Notification.Name) {
            guard let window else { return }
            switch name {
            case NSWindow.willEnterFullScreenNotification:
                state?.isFullScreen = true
            case NSWindow.willExitFullScreenNotification:
                state?.isFullScreen = false
            case NSWindow.didChangeOcclusionStateNotification,
                 NSWindow.didMiniaturizeNotification,
                 NSWindow.didDeminiaturizeNotification:
                state?.isVisible = window.occlusionState.contains(.visible) && !window.isMiniaturized
            default:
                break
            }
            placeButtons()
            DispatchQueue.main.async { [weak self] in self?.placeButtons() }
        }

        private var isPlacing = false

        private func placeButtons() {
            guard !isPlacing,
                  let window,
                  !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let titlebar = close.superview
            else { return }
            isPlacing = true
            defer { isPlacing = false }

            let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { window.standardWindowButton($0) }
            let height = titlebar.bounds.height
            for (index, button) in buttons.enumerated() {
                if !button.postsFrameChangedNotifications { watch(button) }
                let size = button.frame.size
                let centre = min(TrafficLights.centerY, height - size.height / 2)
                let y = titlebar.isFlipped ? centre - size.height / 2 : height - centre - size.height / 2
                let origin = NSPoint(x: TrafficLights.firstX + CGFloat(index) * TrafficLights.spacing, y: y)
                if button.frame.origin != origin { button.setFrameOrigin(origin) }
            }

            let union = buttons.map { $0.convert($0.bounds, to: nil) }.reduce(CGRect.null) { $0.union($1) }
            guard !union.isNull else { return }
            let topLeft = CGRect(x: union.minX, y: window.frame.height - union.maxY, width: union.width, height: union.height)
            if state?.lightsFrame != topLeft { state?.lightsFrame = topLeft }
        }

        private func watch(_ button: NSButton) {
            button.postsFrameChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: button, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.placeButtons() }
            })
        }
    }
}

struct TrafficLightPill: View {
    let window: WindowState

    var body: some View {
        if let lights = window.lightsFrame {
            let pill = lights.insetBy(dx: -TrafficLights.pillPadding.width, dy: -TrafficLights.pillPadding.height)
            Capsule()
                .fill(Color(white: 0.16))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5))
                .frame(width: pill.width, height: pill.height)
                .offset(x: pill.minX, y: pill.minY)
                .allowsHitTesting(false)
        }
    }
}
