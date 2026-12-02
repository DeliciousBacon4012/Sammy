import Foundation

/// Something Sammy moved into its quarantine: what it was, where it came from, and the launch
/// jobs that started it, so all of it can go back.
nonisolated struct QuarantinedItem: Codable, Identifiable, Hashable, Sendable {
    /// A launch agent or daemon that started the item, moved along with it.
    struct Job: Codable, Hashable, Sendable {
        var original: String
        var stored: String
        var label: String?
        /// In /Library/LaunchDaemons: started by the system, not at login.
        var isDaemon: Bool
        var byAdmin: Bool
    }

    var id: UUID
    var name: String
    var original: String
    /// Inside Sammy's quarantine folder, under a name that's no longer an app or bundle, so
    /// macOS can't open it from there.
    var stored: String
    /// Why it was quarantined, like "XProtect: ADLOAD".
    var reason: String
    var date: Date
    /// Moved with the administrator password; putting it back needs it again.
    var byAdmin: Bool
    var owner: Int
    var group: Int
    var jobs: [Job]
    /// A dry run only wrote this down.
    var isDryRun = false
}

/// A launch agent or daemon plist and what it starts.
nonisolated struct LaunchJob: Equatable, Sendable {
    var plist: URL
    var label: String?
    var program: String
    var isDaemon: Bool
}
