import AppKit
import Foundation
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

    public func refresh() async {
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
                    ? "Netwich is running from your Applications folder, so login items and updates behave correctly."
                    : "Netwich is running from \(Bundle.main.bundlePath). Move it to Applications for reliable login items and updates.",
                status: installed ? .ready : .needsAction,
                actionTitle: installed ? nil : "Reveal in Finder"
            )
        )

        next.append(
            Item(
                kind: .security,
                title: quarantined ? "Allow Netwich in Privacy & Security" : "Gatekeeper check passed",
                detail: quarantined
                    ? "macOS marked this download as quarantined. If opening Netwich was blocked, click Open Anyway in Privacy & Security > Security."
                    : "No quarantine flag on the app bundle. Nothing is blocked.",
                status: quarantined ? .needsAction : .ready,
                actionTitle: quarantined ? "Open Privacy & Security" : nil
            )
        )

        next.append(
            Item(
                kind: .administrator,
                title: admin ? "Administrator access available" : "Administrator password needed for system proxy",
                detail: "Accelerated multi-link downloads work without any password. Turning system-wide aggregation on or off changes your Mac's proxy settings, so macOS asks for an administrator password once. Netwich never stores it.",
                status: admin ? .ready : .optional,
                actionTitle: "Open Network Settings"
            )
        )

        next.append(
            Item(
                kind: .loginItem,
                title: loginStatus ? "Starts at login" : (loginNeedsApproval ? "Approve the login item" : "Optionally start at login"),
                detail: loginStatus
                    ? "Netwich is registered as a login item and will restore your preferences when you sign in."
                    : loginNeedsApproval
                        ? "macOS is waiting for you to allow the login item in System Settings > General > Login Items."
                        : "Optional. Enable it to bring Netwich back automatically after a restart.",
                status: loginStatus ? .ready : (loginNeedsApproval ? .needsAction : .optional),
                actionTitle: loginNeedsApproval ? "Open Login Items" : nil
            )
        )

        next.append(
            Item(
                kind: .browserExtension,
                title: extensionBundled ? "Browser extension is bundled" : "Browser extension missing",
                detail: extensionBundled
                    ? "Loadable folders for Chromium (Chrome, Brave, Edge, Arc) and Firefox are bundled inside the app."
                    : "The app bundle has no extension payload. Rebuild with Scripts/package.sh.",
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
        case .loginItem:
            SystemSettingsPane.loginItems.open()
        case .browserExtension:
            revealExtensions()
        }
    }

    public static func extensionFolderURL(for browser: String = "chromium") -> URL? {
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

    public static func detectInstalledBrowsers() -> [DetectedBrowser] {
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
