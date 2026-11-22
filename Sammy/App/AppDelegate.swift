import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Set once the main window appears, so a notification can open Orphaned Files.
    weak var settings: SettingsModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    /// With the menu bar icon showing, closing the window leaves Sammy running there.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !AppPreference.showsMenuBarIconNow
    }

    /// Clicking a leftovers notification opens Orphaned Files.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { showOrphans() }
    }

    /// Shown even while Sammy is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    private func showOrphans() {
        settings?.selection = .orphans
        NSApp.activate()
        if let main = NSApp.windows.first(where: { $0.title == "Sammy" && $0.styleMask.contains(.titled) }) {
            main.makeKeyAndOrderFront(nil)
        } else {
            // Opening the running app again brings its window back.
            NSWorkspace.shared.open(Bundle.main.bundleURL)
        }
    }
}
