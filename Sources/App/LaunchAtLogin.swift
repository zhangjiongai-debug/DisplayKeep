import Foundation
import ServiceManagement

/// Wraps `SMAppService.mainApp` so the menu can show the real login-item state.
enum LaunchAtLogin {
    enum State {
        case enabled
        case disabled
        case requiresApproval
        case notFound
    }

    static var state: State {
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .notFound
        case .notRegistered: return .disabled
        @unknown default: return .disabled
        }
    }

    static func enable() throws {
        try SMAppService.mainApp.register()
    }

    static func disable() throws {
        try SMAppService.mainApp.unregister()
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
