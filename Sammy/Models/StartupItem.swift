import Foundation

/// Something that starts on its own: a login item, or an agent or daemon that launchd runs.
/// Read from macOS's own list of background items, the one Login Items settings shows.
nonisolated struct StartupItem: Identifiable, Hashable, Sendable {
    nonisolated enum Kind: String, Hashable, Sendable {
        /// Opens when you log in.
        case loginItem
        /// Runs in the background for you.
        case agent
        /// Runs in the background for the whole Mac, as root.
        case daemon
    }

    let id: String
    let name: String
    let kind: Kind
    /// An agent or daemon set up the old way, by a plist in a LaunchAgents or LaunchDaemons folder.
    let isLegacy: Bool
    /// Who signed it, as macOS shows it; nil when it isn't signed by a known developer.
    let developer: String?
    let teamID: String?
    let isEnabled: Bool
    /// False when it's switched off in Login Items settings.
    let isAllowed: Bool
    let identifier: String
    /// The plist or app it comes from.
    let url: URL?
    let executablePath: String?
    /// The app it belongs to, by name, when it comes with one.
    let parentName: String?
    /// For everyone (UID -2 in macOS's list) rather than this user.
    let isSystemWide: Bool
    /// When its file appeared on the Mac.
    var appeared: Date?

    var isSigned: Bool { developer != nil || teamID != nil }
}
