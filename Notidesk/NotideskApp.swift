import SwiftUI
import AppKit

@main
struct NotideskApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app = AppState()

    var body: some Scene {
        Window("Notidesk", id: "main") {
            ContentView()
                .environment(app)
                .preferredColorScheme(app.colorScheme)
                .frame(minWidth: 760, idealWidth: 1100, maxWidth: .infinity,
                       minHeight: 520, idealHeight: 760, maxHeight: .infinity)
                .background(MainWindowHook())
                .onAppear {
                    TrayConfig.shared.minimizeToTrayOnClose = app.settings.minimizeToTrayOnClose
                    TrayConfig.shared.onShutdown = { app.shutdown() }
                }
        }
        .defaultSize(width: 1100, height: 760)
        .commands { AppCommands(app: app) }

        Settings {
            SettingsView()
                .environment(app)
                .preferredColorScheme(app.colorScheme)
        }

        MenuBarExtra {
            MenuBarContent()
                .environment(app)
        } label: {
            Image(nsImage: MenuBarIcon.image(unread: app.totalUnread > 0))
        }
    }
}

/// File menu commands for the main window's sheets.
private struct AppCommands: Commands {
    let app: AppState

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Notidesk") {
                NSApp.orderFrontStandardAboutPanel(nil)
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("Subscribe to Topic…") {
                ShowMainWindow.shared.action?()
                app.activeSheet = .subscribe
            }
            .keyboardShortcut("n")
            Button("Publish Notification…") {
                ShowMainWindow.shared.action?()
                app.activeSheet = .publish
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button("Connect an Agent…") {
                ShowMainWindow.shared.action?()
                app.activeSheet = .connectAgent(nil)
            }
        }
    }
}

/// The menu shown from the menu bar icon: recent messages and app commands.
private struct MenuBarContent: View {
    @Environment(AppState.self) private var app
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let recent = Array(app.manager.messages.prefix(5))
        if recent.isEmpty {
            Text("No notifications yet")
        } else {
            Section("Recent") {
                ForEach(recent) { message in
                    Button {
                        app.openTopic(server: message.serverUrl, topic: message.topic)
                    } label: {
                        Text(message.emojiPrefix() + message.displayTitle
                             + (message.plainBody.isEmpty ? "" : " — " + message.plainBody))
                    }
                }
            }
        }
        Divider()
        Button("Open Notidesk") { ShowMainWindow.shared.action?() }
            .keyboardShortcut("o")
        Toggle("Show Notifications", isOn: Binding(
            get: { app.settings.notificationsEnabled },
            set: { value in app.updateSettings { $0.notificationsEnabled = value } }))
        Button("Settings…") {
            AppActivation.showInDock()
            openSettings()
        }
        .keyboardShortcut(",")
        Divider()
        Button("Quit Notidesk") {
            app.shutdown()
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

/// Captures `openWindow` so AppKit callers (notification clicks, the Dock,
/// the menu bar) can bring the main window back.
private struct MainWindowHook: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear.onAppear {
            ShowMainWindow.shared.action = {
                AppActivation.showInDock()
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }
}

/// Bridges window-lifecycle policy and shutdown to the AppKit delegate, which is
/// instantiated before the SwiftUI scene and can't read the view model directly.
@MainActor
final class TrayConfig {
    static let shared = TrayConfig()
    var minimizeToTrayOnClose = true
    var onShutdown: (() -> Void)?
    private init() {}
}

/// Whether the main window is on screen (used for unread counting).
@MainActor
final class MainWindowTracker {
    static let shared = MainWindowTracker()
    var isVisible: Bool {
        NSApp.windows.contains { AppActivation.isMainWindow($0) && $0.isVisible && !$0.isMiniaturized }
    }
    private init() {}
}

/// Switches between a regular app (Dock icon and menu bar) while a window is
/// open and a menu-bar-only app after the last window closes, when
/// "Keep running in the menu bar" is on.
@MainActor
enum AppActivation {
    /// True from a start at login until a window is shown for the first time.
    static private(set) var startedHidden = false

    /// Started by macOS at login: stay in the menu bar. SwiftUI has already put the main
    /// window on screen, but nothing is drawn yet; it is only ordered out, so its view
    /// still sets up `ShowMainWindow` for the menu bar and notification clicks.
    static func startHidden() {
        startedHidden = true
        NSApp.setActivationPolicy(.accessory)
        for window in NSApp.windows where isMainWindow(window) { window.orderOut(nil) }
    }

    static func isMainWindow(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.hasPrefix("main") == true
    }

    /// A titled window the user works in (not the menu bar menu or a panel).
    static func isAppWindow(_ window: NSWindow) -> Bool {
        window.styleMask.contains(.titled) && !(window is NSPanel)
    }

    static func showInDock() {
        startedHidden = false
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
    }

    static func hideFromDockIfNoWindows(closing: NSWindow?) {
        guard TrayConfig.shared.minimizeToTrayOnClose else { return }
        let remaining = NSApp.windows.contains {
            $0 !== closing && isAppWindow($0) && $0.isVisible
        }
        if !remaining { NSApp.setActivationPolicy(.accessory) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if LoginItemService.isLoginLaunch {
            AppActivation.startHidden()
        } else {
            NSApp.setActivationPolicy(.regular)
            DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
        }

        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let window, AppActivation.isAppWindow(window) else { return }
                AppActivation.hideFromDockIfNoWindows(closing: window)
            }
        }
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let window, AppActivation.isAppWindow(window) else { return }
                AppActivation.showInDock()
            }
        }
    }

    /// With "Keep running in the menu bar" on, closing the last window keeps the
    /// app (and its streaming connections) alive in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Hiding the window at login counts as closing it; that must not quit the app.
        MainActor.assumeIsolated { !TrayConfig.shared.minimizeToTrayOnClose && !AppActivation.startedHidden }
    }

    /// Re-open the main window when the Dock icon is clicked with no window open.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainActor.assumeIsolated { ShowMainWindow.shared.action?() } }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { TrayConfig.shared.onShutdown?() }
        Log.stop()
    }
}
