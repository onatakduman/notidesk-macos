import SwiftUI
import AppKit

@main
struct NtfyDesktopApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app = AppState()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Notidesk", id: "main") {
            ContentView()
                .environment(app)
                .preferredColorScheme(app.colorScheme)
                .frame(minWidth: 760, idealWidth: 1100, maxWidth: .infinity,
                       minHeight: 560, idealHeight: 760, maxHeight: .infinity)
                .onAppear {
                    TrayConfig.shared.minimizeToTrayOnClose = app.settings.minimizeToTrayOnClose
                    TrayConfig.shared.onShutdown = { app.shutdown() }
                    ShowMainWindow.shared.action = {
                        NSApp.activate(ignoringOtherApps: true)
                        openMainWindow()
                    }
                }
        }
        .defaultSize(width: 1100, height: 760)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Notidesk") {
                    NSApp.orderFrontStandardAboutPanel(nil)
                }
            }
        }

        MenuBarExtra("Notidesk", image: "MenuBarIcon") {
            Button("Open Notidesk") {
                NSApp.activate(ignoringOtherApps: true)
                openMainWindow()
            }
            Divider()
            Button("Quit Notidesk") {
                app.shutdown()
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }

    private func openMainWindow() {
        openWindow(id: "main")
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

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Bring the app (and its window) to the front on launch. As an accessory
    /// (menu-bar) app its window can otherwise appear unfocused behind others.
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
    }

    /// When "keep running in the menu bar" is on, closing the last window keeps
    /// the app (and its streaming connections) alive in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !TrayConfig.shared.minimizeToTrayOnClose
    }

    /// Re-open the main window when the dock icon is clicked with no window open.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { ShowMainWindow.shared.action?() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        TrayConfig.shared.onShutdown?()
    }
}
