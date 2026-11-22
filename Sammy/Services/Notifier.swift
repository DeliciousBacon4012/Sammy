import Foundation
import OSLog
import UserNotifications

/// Tells the user an app they removed left files behind.
protocol LeftoverNotifying: Sendable {
    func leftovers(of appName: String, count: Int) async
}

/// A notification from Sammy. macOS asks the user's permission the first time.
struct LiveNotifier: LeftoverNotifying {
    static let category = "leftovers"

    func leftovers(of appName: String, count: Int) async {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = count == 1
            ? String(localized: "\(appName) left 1 file behind")
            : String(localized: "\(appName) left \(count) files behind")
        content.body = String(localized: "Review them in Sammy's Orphaned Files to move them to the Trash too.")
        content.categoryIdentifier = Self.category
        try? await center.add(UNNotificationRequest(identifier: "leftovers.\(appName)", content: content, trigger: nil))
    }
}

/// A dry run never asks for permission to notify; it logs instead.
struct DryRunNotifier: LeftoverNotifying {
    func leftovers(of appName: String, count: Int) async {
        Log.app.info("Dry run: would notify that \(appName, privacy: .public) left \(count) files")
    }
}
