import Foundation
import ServiceManagement

/// Registers/unregisters the app as a "launch at login" item using the modern
/// `SMAppService.mainApp` API (macOS 13+). No helper bundle or entitlement needed.
enum LoginItemService {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            NSLog("LoginItem setEnabled(\(enabled)) failed: \(error.localizedDescription)")
        }
    }
}
