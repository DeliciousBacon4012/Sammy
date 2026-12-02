import Foundation

/// A Maintenance task: macOS's own tools, run on request. None deletes the user's files.
nonisolated enum MaintenanceTask: String, CaseIterable, Identifiable, Hashable, Sendable, Codable {
    case flushDNS, reindexSpotlight, thinSnapshots, rebuildLaunchServices, freeMemory, verifyDisk

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flushDNS: String(localized: "Flush DNS Cache")
        case .reindexSpotlight: String(localized: "Reindex Spotlight")
        case .thinSnapshots: String(localized: "Thin Local Snapshots")
        case .rebuildLaunchServices: String(localized: "Rebuild Launch Services")
        case .freeMemory: String(localized: "Free Up Memory")
        case .verifyDisk: String(localized: "Verify Startup Disk")
        }
    }

    /// What it does and when it helps, plainly.
    var detail: String {
        switch self {
        case .flushDNS: String(localized: "Forgets the addresses macOS saved for websites. Helps when a site moved or won't load here but loads elsewhere.")
        case .reindexSpotlight: String(localized: "Builds Spotlight's index of the startup disk again. Helps when search misses files. Spotlight is slow for an hour or so while it works.")
        case .thinSnapshots: String(localized: "Removes Time Machine's local snapshots on this Mac, which macOS keeps until the space is needed. Backups on your backup disk stay.")
        case .rebuildLaunchServices: String(localized: "Rebuilds the list behind Open With and each file's default app. Helps when Open With shows duplicates or apps that are gone.")
        case .freeMemory: String(localized: "Clears the disk cache from memory. macOS manages memory well by itself, so this rarely helps for long.")
        case .verifyDisk: String(localized: "Checks the startup disk for errors without changing anything. It can take a few minutes.")
        }
    }

    var systemImage: String {
        switch self {
        case .flushDNS: "network"
        case .reindexSpotlight: "magnifyingglass"
        case .thinSnapshots: "clock.arrow.circlepath"
        case .rebuildLaunchServices: "square.stack.3d.up"
        case .freeMemory: "memorychip"
        case .verifyDisk: "internaldrive"
        }
    }

    var needsAdmin: Bool {
        switch self {
        case .flushDNS, .reindexSpotlight, .thinSnapshots, .freeMemory: true
        case .rebuildLaunchServices, .verifyDisk: false
        }
    }

    /// The programs run, in order.
    var arguments: [[String]] {
        switch self {
        case .flushDNS: [["/usr/bin/dscacheutil", "-flushcache"], [Tool.killall.rawValue, "-HUP", "mDNSResponder"]]
        case .reindexSpotlight: [["/usr/bin/mdutil", "-E", "/"]]
        // Asks for far more than the disk holds, at the highest urgency, so every snapshot that can go goes.
        case .thinSnapshots: [[Tool.tmutil.rawValue, "thinlocalsnapshots", "/", "999999999999999", "4"]]
        case .freeMemory: [["/usr/sbin/purge"]]
        case .rebuildLaunchServices: [[Tool.lsregister.rawValue, "-kill", "-r", "-domain", "local", "-domain", "system", "-domain", "user"]]
        case .verifyDisk: [[Tool.diskutil.rawValue, "verifyVolume", "/"]]
        }
    }

    /// The tool and its arguments for a task that runs without the password.
    var command: (tool: Tool, arguments: [String])? {
        switch self {
        case .rebuildLaunchServices: (.lsregister, Array(arguments[0].dropFirst()))
        case .verifyDisk: (.diskutil, Array(arguments[0].dropFirst()))
        default: nil
        }
    }

    /// What a finished run says, from its output.
    static func summary(of task: MaintenanceTask, output: CommandOutput?) -> (worked: Bool, text: String) {
        guard let output else { return (false, String(localized: "Didn't finish.")) }
        switch task {
        case .verifyDisk:
            let text = output.text
            if output.status == 0, text.localizedCaseInsensitiveContains("appears to be OK") {
                return (true, String(localized: "No problems found."))
            }
            return (false, lastLine(of: output) ?? String(localized: "Didn't say the disk is OK. Run First Aid in Disk Utility to look closer."))
        default:
            return output.status == 0 ? (true, String(localized: "Done.")) : (false, lastLine(of: output) ?? String(localized: "Didn't work."))
        }
    }

    /// What a tool said last, which is usually why it stopped.
    private static func lastLine(of output: CommandOutput) -> String? {
        output.text.split(whereSeparator: \.isNewline).last.map { String($0).trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
    }
}
