import AppKit
import Observation
import ServiceManagement

/// The "Open at login" item (`SMAppService.mainApp`, no helper bundle or entitlement
/// needed). macOS owns the state: the user can also change it in System Settings, so it
/// is read from there and never re-applied on launch.
@MainActor
@Observable
final class LoginItemService {
    private(set) var isEnabled = false
    /// Registered, but switched off by the user in System Settings › Login Items.
    private(set) var requiresApproval = false
    private(set) var errorMessage: String?

    init() { refresh() }

    /// Re-reads the state (call when the app becomes active).
    func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled
        requiresApproval = status == .requiresApproval
    }

    func setEnabled(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("LoginItem setEnabled(\(enabled)) failed: \(error.localizedDescription)")
            // An item waiting for approval also makes register() throw; the settings
            // page explains that case.
            if SMAppService.mainApp.status != .requiresApproval {
                errorMessage = error.localizedDescription
            }
        }
        refresh()
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }

    /// True when macOS started the app at sign-in. Only valid during
    /// `applicationWillFinishLaunching` and `applicationDidFinishLaunching`.
    static var isLoginLaunch: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication
            && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
