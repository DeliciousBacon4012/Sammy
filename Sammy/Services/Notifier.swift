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

/// Tells the user the camera or a microphone turned on.
protocol MediaNotifying: Sendable {
    func mediaTurnedOn(title: String, body: String) async
}

extension LiveNotifier: MediaNotifying {
    nonisolated static let mediaCategory = "media"

    func mediaTurnedOn(title: String, body: String) async {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = Self.mediaCategory
        try? await center.add(UNNotificationRequest(identifier: "media.\(UUID().uuidString)", content: content, trigger: nil))
    }
}

extension DryRunNotifier: MediaNotifying {
    func mediaTurnedOn(title: String, body: String) async {
        Log.app.info("Dry run: would notify \(title, privacy: .public): \(body, privacy: .public)")
    }
}

/// Tells the user that a new file matched malware rules, or that something new will start
/// itself at login.
protocol ProtectionNotifying: Sendable {
    func malwareFound(in name: String, rule: String) async
    func newLaunchJob(_ label: String, program: String) async
}

extension LiveNotifier: ProtectionNotifying {
    nonisolated static let malwareCategory = "malware"
    nonisolated static let launchJobCategory = "launchJob"

    func malwareFound(in name: String, rule: String) async {
        await post(
            title: String(localized: "\(name) matches malware"),
            body: String(localized: "It matches XProtect's rule for \(rule). Review it in Sammy's Malware Scan to quarantine it."),
            category: Self.malwareCategory, id: "malware.\(name)"
        )
    }

    func newLaunchJob(_ label: String, program: String) async {
        await post(
            title: String(localized: "Something new starts at login"),
            body: String(localized: "\(label) was added. It runs \(program). Review it in Sammy's Suspicious Items."),
            category: Self.launchJobCategory, id: "launchJob.\(label)"
        )
    }

    private func post(title: String, body: String, category: String, id: String) async {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = category
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}

extension DryRunNotifier: ProtectionNotifying {
    func malwareFound(in name: String, rule: String) async {
        Log.app.info("Dry run: would notify that \(name, privacy: .public) matches \(rule, privacy: .public)")
    }

    func newLaunchJob(_ label: String, program: String) async {
        Log.app.info("Dry run: would notify that \(label, privacy: .public) starts \(program, privacy: .public) at login")
    }
}
