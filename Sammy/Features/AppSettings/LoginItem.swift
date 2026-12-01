import Observation
import OSLog
import ServiceManagement

/// Turns Sammy's own login item on and off.
protocol LoginItemControlling {
    var isEnabled: Bool { get }
    /// On, but waiting for the user to allow it in System Settings › General › Login Items.
    var needsApproval: Bool { get }
    func setEnabled(_ on: Bool) throws
}

/// macOS's own login item for the app, the one listed in Login Items.
struct LiveLoginItem: LoginItemControlling {
    var isEnabled: Bool { SMAppService.mainApp.status == .enabled || needsApproval }
    var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    func setEnabled(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

/// For `-SammyDryRun 1`: remembers the choice until Sammy quits and changes nothing.
final class DryRunLoginItem: LoginItemControlling {
    private(set) var isEnabled = false
    var needsApproval: Bool { false }

    func setEnabled(_ on: Bool) throws {
        Log.apply.info("Dry run: would \(on ? "add" : "remove", privacy: .public) Sammy's login item")
        isEnabled = on
    }
}

/// The Open at Login switch's state. macOS keeps the real answer, so it's read each time
/// Settings opens rather than stored.
@Observable
final class LoginItem {
    private(set) var isEnabled = false
    private(set) var needsApproval = false
    var errorMessage: String?

    @ObservationIgnored private let controller: any LoginItemControlling

    init(controller: any LoginItemControlling) {
        self.controller = controller
        refresh()
    }

    func refresh() {
        isEnabled = controller.isEnabled
        needsApproval = controller.needsApproval
    }

    func setEnabled(_ on: Bool) {
        do {
            try controller.setEnabled(on)
        } catch {
            errorMessage = on
                ? String(localized: "macOS didn't add Sammy to Login Items.")
                : String(localized: "macOS didn't remove Sammy from Login Items.")
            Log.app.error("Login item change failed: \(error.logCode, privacy: .public)")
        }
        refresh()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
