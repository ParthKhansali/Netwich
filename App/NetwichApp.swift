import AppKit
import MergeKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var appState: AppState?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(appState?.keepRunningOnClose ?? true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let appState {
            appState.activateWindow()
        } else if !flag {
            for window in sender.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
            }
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState?.cleanupOnQuit()
    }
}

@main
struct NetwichApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var state = AppState()

    var body: some Scene {
        WindowGroup {
            RootView(state: state)
                .onAppear { appDelegate.appState = state }
                .onOpenURL(perform: handleURL)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1180, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Download...") {
                    NotificationCenter.default.post(name: .openNewDownloadSheet, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Batch Import Links...") {
                    NotificationCenter.default.post(name: .openBatchDownloadSheet, object: nil)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button("Resume All Downloads") { state.resumeAllDownloads() }
                    .keyboardShortcut("r", modifiers: [.command, .option])

                Button("Pause All Downloads") { state.pauseAllDownloads() }
                    .keyboardShortcut("p", modifiers: [.command, .option])

                Divider()

                Button("Open Downloads Folder") { state.openDefaultDownloadFolder() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
            }

            CommandMenu("Aggregation") {
                Button(state.isOn ? "Pause Aggregation" : "Start Aggregation") {
                    Task { await state.setOn(!state.isOn) }
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(state.phase == .activating)

                Divider()

                ForEach(AggregationMode.allCases) { mode in
                    Button {
                        state.mode = mode
                    } label: {
                        if state.mode == mode {
                            Label(mode.title, systemImage: "checkmark")
                        } else {
                            Text(mode.title)
                        }
                    }
                }

                Divider()

                Button("Copy Terminal Proxy Command") {
                    state.copyProxyCommand()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])

                Button("Run Diagnostics") {
                    NotificationCenter.default.post(name: .selectTab, object: "diagnostics")
                    Task { await state.runDiagnostics() }
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }

            CommandMenu("View") {
                Button("Overview") { NotificationCenter.default.post(name: .selectTab, object: "overview") }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Connections & Rules") { NotificationCenter.default.post(name: .selectTab, object: "connections") }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Downloads") { NotificationCenter.default.post(name: .selectTab, object: "downloads") }
                    .keyboardShortcut("3", modifiers: .command)
                Button("History") { NotificationCenter.default.post(name: .selectTab, object: "history") }
                    .keyboardShortcut("4", modifiers: .command)
                Button("Diagnostics") { NotificationCenter.default.post(name: .selectTab, object: "diagnostics") }
                    .keyboardShortcut("5", modifiers: .command)
                Button("Browser Extension") { NotificationCenter.default.post(name: .selectTab, object: "extensionPack") }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                Button("Settings") { NotificationCenter.default.post(name: .selectTab, object: "settings") }
                    .keyboardShortcut("6", modifiers: .command)

                Divider()

                Button("Toggle Live Flows Panel") {
                    NotificationCenter.default.post(name: .toggleFlowsPanel, object: nil)
                }
                .keyboardShortcut("l", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarView(state: state)
        } label: {
            HStack(spacing: 4) {
                NetwichBrand.menuBarIcon(active: state.isOn)
                if state.showSpeedInMenuBar && (state.isOn || state.activeDownloadsCount > 0) && state.currentDownloadSpeedBytesPerSec > 20_000 {
                    Text(ByteFormat.rate(state.currentDownloadSpeedBytesPerSec))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                }
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(state: state)
                .background(Theme.background)
                .preferredColorScheme(.dark)
                .frame(minWidth: 680, idealWidth: 740, minHeight: 500, idealHeight: 580)
        }
    }

    private func handleURL(_ url: URL) {
        state.activateWindow()
        guard url.scheme == "netwich" || url.scheme == "merge" else { return }

        if url.host == "tab" {
            let name = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            NotificationCenter.default.post(name: .selectTab, object: name.isEmpty ? "overview" : name)
            return
        }

        if url.host == "setup" {
            NotificationCenter.default.post(name: .openSetupSheet, object: nil)
            return
        }

        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let raw = components.queryItems?.first(where: { $0.name == "url" })?.value,
           let target = URL(string: raw),
           let scheme = target.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            state.addDownload(url: target)
            return
        }

        if url.host == "open" || url.path.isEmpty {
            state.activateWindow()
        }
    }
}

extension Notification.Name {
    static let openNewDownloadSheet = Notification.Name("dev.parth.netwich.openNewDownload")
    static let openBatchDownloadSheet = Notification.Name("dev.parth.netwich.openBatchDownload")
    static let openSetupSheet = Notification.Name("dev.parth.netwich.openSetup")
    static let selectTab = Notification.Name("dev.parth.netwich.selectTab")
    static let toggleFlowsPanel = Notification.Name("dev.parth.netwich.toggleFlowsPanel")
}
