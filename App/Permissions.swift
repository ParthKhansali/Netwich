import AppKit
import Foundation
import MergeKit
import Observation

/// Every macOS surface Netwich needs, checked live and explained in plain language.
@MainActor
@Observable
public final class PermissionCenter {

    public enum Status: Equatable {
        case ready
        case needsAction
        case optional
        case unknown

        public var isSatisfied: Bool { self == .ready || self == .optional }
    }

    public enum Kind: String, Identifiable, CaseIterable {
        case installation
        case security
        case administrator
        case autoTether
        case loginItem
        case browserExtension

        public var id: String { rawValue }
    }

    public struct Item: Identifiable, Equatable {
        public var kind: Kind
        public var title: String
        public var detail: String
        public var status: Status
        public var actionTitle: String?

        public var id: String { kind.rawValue }
    }

    public private(set) var items: [Item] = []
    public private(set) var hasFinishedFirstScan = false

    public init() {}

    public var requiredItems: [Item] {
        items.filter { $0.status != .optional }
    }

    public var blockingCount: Int {
        items.filter { $0.status == .needsAction }.count
    }

    public var isReady: Bool {
        blockingCount == 0
    }

    public var onCopyMessage: ((String) -> Void)?

    public func refresh(tetherState: AutoTetherState? = nil) async {
        let installed = Self.isInstalledInApplications()
        let quarantined = Self.hasQuarantineAttribute(Bundle.main.bundlePath)
        let admin = Self.isAdminUser()
        let loginStatus = LaunchAtLogin.isEnabled
        let loginNeedsApproval = LaunchAtLogin.requiresApproval
        let extensionBundled = Self.bundledExtensionsExist()

        var next: [Item] = []

        next.append(
            Item(
                kind: .installation,
                title: installed ? "Installed in Applications" : "Move Netwich to Applications",
                detail: installed
                    ? "Running from Applications, so login items and updates behave properly."
                    : "Running from \(Bundle.main.bundlePath). Move it to Applications for reliable login items and updates.",
                status: installed ? .ready : .needsAction,
                actionTitle: installed ? nil : "Reveal in Finder"
            )
        )

        next.append(
            Item(
                kind: .security,
                title: quarantined ? "Allow Netwich in Privacy & Security" : "Gatekeeper check passed",
                detail: quarantined
                    ? "macOS quarantined this download. Click Open Anyway in Privacy & Security > Security if launch is blocked."
                    : "No quarantine flag on the app bundle.",
                status: quarantined ? .needsAction : .ready,
                actionTitle: quarantined ? "Open Privacy & Security" : nil
            )
        )

        next.append(
            Item(
                kind: .administrator,
                title: admin ? "System proxy access ready" : "Admin password needed for system proxy",
                detail: "Multi-link downloads need no password. Start Stacking asks macOS once to update proxy settings and restores them on quit.",
                status: admin ? .ready : .optional,
                actionTitle: admin ? nil : "Open Network Settings"
            )
        )

        if let tetherState {
            switch tetherState {
            case .connected, .watching, .detecting, .connecting:
                next.append(
                    Item(
                        kind: .autoTether,
                        title: "Android USB Auto-Tether ready",
                        detail: "Passwordless TetherKit rule is active. Plug in an Android phone over USB to connect automatically via IOKit.",
                        status: .ready,
                        actionTitle: nil
                    )
                )
            case .needsPermission:
                next.append(
                    Item(
                        kind: .autoTether,
                        title: "Android USB Auto-Tether needs one-time rule",
                        detail: "Copy the safe sudoers command and run it once in Terminal (validated with visudo -cf) so background tethering never prompts.",
                        status: .needsAction,
                        actionTitle: "Copy Setup Command"
                    )
                )
            case .unavailable:
                next.append(
                    Item(
                        kind: .autoTether,
                        title: "Android USB driver optional",
                        detail: "iPhone USB works natively. Install tetherkit-cli via Homebrew only if you tether an Android phone over USB.",
                        status: .optional,
                        actionTitle: nil
                    )
                )
            case .disabled, .error:
                next.append(
                    Item(
                        kind: .autoTether,
                        title: "Android USB Auto-Tether available",
                        detail: "Turn Auto-Tether on inside Connections > USB Tethering to auto-connect on cable plug-in.",
                        status: .optional,
                        actionTitle: nil
                    )
                )
            }
        }

        next.append(
            Item(
                kind: .loginItem,
                title: loginStatus ? "Starts at login" : (loginNeedsApproval ? "Approve the login item" : "Start at login (optional)"),
                detail: loginStatus
                    ? "Netwich launches automatically when you sign in."
                    : loginNeedsApproval
                        ? "Approve Netwich in System Settings > General > Login Items."
                        : "Helpful if you want USB Auto-Tether always armed in the background.",
                status: loginStatus ? .ready : (loginNeedsApproval ? .needsAction : .optional),
                actionTitle: loginNeedsApproval ? "Open Login Items" : nil
            )
        )

        next.append(
            Item(
                kind: .browserExtension,
                title: extensionBundled ? "Browser extension bundled inside app" : "Browser extension missing",
                detail: extensionBundled
                    ? "No separate ZIP download needed on macOS. Add directly from Downloads > Browser Extension."
                    : "Rebuild with Scripts/build.sh to bundle the extension.",
                status: extensionBundled ? .ready : .needsAction,
                actionTitle: extensionBundled ? "Reveal Extension Folder" : nil
            )
        )

        items = next
        hasFinishedFirstScan = true
    }

    public func performAction(for item: Item) {
        switch item.kind {
        case .installation:
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        case .security:
            SystemSettingsPane.privacy.open()
        case .administrator:
            SystemSettingsPane.network.open()
        case .autoTether:
            let cli = "/opt/homebrew/bin/tetherkit-cli"
            let rule = AutoTetherManager.sudoersLine(cliPath: cli, username: NSUserName())
            let cmd = "T=$(mktemp) && printf '%s\\n' '\(rule)' > \"$T\" && sudo visudo -cf \"$T\" && sudo install -m 440 -o root -g wheel \"$T\" /etc/sudoers.d/netwich-tether; rm -f \"$T\""
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(cmd, forType: .string)
            onCopyMessage?("Copied visudo-validated command. Paste in Terminal once.")
        case .loginItem:
            SystemSettingsPane.loginItems.open()
        case .browserExtension:
            revealExtensions()
        }
    }

    nonisolated public static func extensionFolderURL(for browser: String = "chromium") -> URL? {
        let candidates: [URL?]
        if browser == "firefox" {
            candidates = [
                Bundle.main.resourceURL?.appendingPathComponent("extensions/firefox"),
                Bundle.main.resourceURL?.appendingPathComponent("extension/firefox"),
                Bundle.main.resourceURL?.appendingPathComponent("extensions")
            ]
        } else {
            candidates = [
                Bundle.main.resourceURL?.appendingPathComponent("extensions/chromium"),
                Bundle.main.resourceURL?.appendingPathComponent("extensions/chrome"),
                Bundle.main.resourceURL?.appendingPathComponent("extension/chrome"),
                Bundle.main.resourceURL?.appendingPathComponent("extensions")
            ]
        }
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    nonisolated public static func detectInstalledBrowsers() -> [DetectedBrowser] {
        let catalog: [(id: String, name: String, appName: String, family: String, url: String)] = [
            ("chrome", "Google Chrome", "Google Chrome.app", "chromium", "chrome://extensions"),
            ("brave", "Brave Browser", "Brave Browser.app", "chromium", "brave://extensions"),
            ("edge", "Microsoft Edge", "Microsoft Edge.app", "chromium", "edge://extensions"),
            ("arc", "Arc", "Arc.app", "chromium", "arc://extensions"),
            ("vivaldi", "Vivaldi", "Vivaldi.app", "chromium", "vivaldi://extensions"),
            ("chromium", "Chromium", "Chromium.app", "chromium", "chrome://extensions"),
            ("opera", "Opera", "Opera.app", "chromium", "opera://extensions"),
            ("firefox", "Firefox", "Firefox.app", "firefox", "about:debugging#/runtime/this-firefox"),
            ("zen", "Zen", "Zen.app", "firefox", "about:debugging#/runtime/this-firefox")
        ]
        let roots = [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        var found: [DetectedBrowser] = []
        for entry in catalog {
            for root in roots {
                let candidate = root.appendingPathComponent(entry.appName)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    found.append(DetectedBrowser(id: entry.id, name: entry.name, appURL: candidate, family: entry.family, extensionsURLString: entry.url))
                    break
                }
            }
        }
        return found
    }

    public static func hasSafariInstalled() -> Bool {
        FileManager.default.fileExists(atPath: "/Applications/Safari.app")
    }

    public enum ExtensionTabOpenResult: Equatable, Sendable {
        case openedDirectly
        case permissionDenied
        case unavailable
        case failed(String)
    }

    /// Opens a Chromium browser's internal extensions page in a new tab via AppleEvents.
    /// Returns `.permissionDenied` if the user declined Automation access (-1743), or `.unavailable`
    /// for browsers without tab scripting (Firefox/Zen), so callers can fall back cleanly.
    nonisolated public static func openExtensionsTab(for browser: DetectedBrowser) -> ExtensionTabOpenResult {
        guard browser.family == "chromium" else { return .unavailable }
        guard let bundleID = Bundle(url: browser.appURL)?.bundleIdentifier,
              !bundleID.isEmpty else {
            return .unavailable
        }
        let targetURL = browser.extensionsURLString
        let isSafeBundle = bundleID.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" || $0 == "_"
        }
        let isSafeURL = targetURL.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || ":/#-_.".unicodeScalars.contains($0)
        }
        guard isSafeBundle, isSafeURL else { return .failed("Invalid browser target") }

        let source = """
        tell application id "\(bundleID)"
            activate
            if (count of windows) = 0 then
                make new window
                set URL of active tab of front window to "\(targetURL)"
            else
                make new tab at end of tabs of front window with properties {URL:"\(targetURL)"}
            end if
        end tell
        """
        guard let script = NSAppleScript(source: source) else {
            return .failed("Could not create browser script")
        }
        var error: NSDictionary?
        _ = script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -1743 { return .permissionDenied }
            let message = (error[NSAppleScript.errorMessage] as? String) ?? "Script error \(code)"
            return .failed(message)
        }
        return .openedDirectly
    }

    public func revealExtensions(browser: String = "chromium") {
        if let url = Self.extensionFolderURL(for: browser) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    static func isInstalledInApplications() -> Bool {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/")
    }

    static func hasQuarantineAttribute(_ path: String) -> Bool {
        let name = "com.apple.quarantine"
        return path.withCString { pathPtr in
            name.withCString { namePtr in
                getxattr(pathPtr, namePtr, nil, 0, 0, 0) >= 0
            }
        }
    }

    static func isAdminUser() -> Bool {
        let adminGID: Int32 = 80
        guard let username = NSUserName().cString(using: .utf8) else { return false }
        var groups = [Int32](repeating: 0, count: 64)
        var count = Int32(groups.count)
        let result = groups.withUnsafeMutableBufferPointer { buffer in
            getgrouplist(username, Int32(getgid()), buffer.baseAddress, &count)
        }
        guard result >= 0 else { return false }
        return groups.prefix(Int(count)).contains(adminGID)
    }

    static func bundledExtensionsExist() -> Bool {
        extensionFolderURL(for: "chromium") != nil || extensionFolderURL(for: "firefox") != nil
    }
}

public struct DetectedBrowser: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let appURL: URL
    public let family: String // "chromium" or "firefox"
    public let extensionsURLString: String

    public init(id: String, name: String, appURL: URL, family: String, extensionsURLString: String) {
        self.id = id
        self.name = name
        self.appURL = appURL
        self.family = family
        self.extensionsURLString = extensionsURLString
    }
}

public enum SystemSettingsPane {
    case privacy
    case loginItems
    case network
    case extensions

    public var url: URL? {
        let identifier: String
        switch self {
        case .privacy: identifier = "com.apple.settings.PrivacySecurity.extension"
        case .loginItems: identifier = "com.apple.LoginItems-Settings.extension"
        case .network: identifier = "com.apple.Network-Settings.extension"
        case .extensions: identifier = "com.apple.ExtensionsPreferences"
        }
        return URL(string: "x-apple.systempreferences:\(identifier)")
    }

    public func open() {
        guard let url else { return }
        NSWorkspace.shared.open(url)
    }
}
