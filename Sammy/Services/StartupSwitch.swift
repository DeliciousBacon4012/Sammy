import Foundation
import OSLog

nonisolated enum StartupSwitchError: Error, Equatable {
    /// Not an agent or daemon Sammy can switch; Login Items settings does it.
    case unsupported
    case failed
}

/// Turns an agent or daemon off, so it stops now and launchd won't start it again, or back on,
/// the way `launchctl` does. Agents are this user's, so they need no password; daemons run for
/// the whole Mac, so they go through the administrator batch. A dry run logs and changes nothing.
nonisolated struct StartupSwitch: Sendable {
    var commands: any CommandRunning
    var admin: any AdminRunning
    var uid = Int(getuid())
    var isDryRun: Bool

    @concurrent
    func set(_ item: StartupItem, on: Bool) async throws {
        guard item.canSwitch, let label = item.label, let plist = item.url?.path else { throw StartupSwitchError.unsupported }
        switch item.kind {
        case .agent:
            let service = "gui/\(uid)/\(label)"
            // The second step fails when it's already stopped or already running, which is fine.
            let steps = on
                ? [["enable", service], ["bootstrap", "gui/\(uid)", plist]]
                : [["disable", service], ["bootout", service]]
            if isDryRun {
                Log.apply.info("Dry run: would run launchctl \(steps[0].joined(separator: " "), privacy: .public), then launchctl \(steps[1].joined(separator: " "), privacy: .public)")
                return
            }
            guard let output = await commands.run(.launchctl, steps[0]), output.status == 0 else { throw StartupSwitchError.failed }
            _ = await commands.run(.launchctl, steps[1])
        case .daemon:
            let prompt = on
                ? String(localized: "Sammy wants to turn on \(item.displayName).")
                : String(localized: "Sammy wants to turn off \(item.displayName).")
            let results = try await admin.run([[.launchDaemon(label: label, plist: plist, on: on)]], prompt: prompt)
            guard results.first == true else { throw StartupSwitchError.failed }
        case .loginItem:
            throw StartupSwitchError.unsupported
        }
    }
}
