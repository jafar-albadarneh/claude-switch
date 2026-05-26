import Foundation
import ServiceManagement

/// Thin wrapper over `SMAppService.mainApp`. Lets the menu toggle whether
/// Claude Switch starts when the user logs in. The system surfaces the
/// resulting entry under System Settings → General → Login Items.
@MainActor
enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ value: Bool) throws {
        if value {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
