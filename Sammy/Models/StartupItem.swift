import Foundation

/// Something that starts on its own: a login item, or an agent or daemon that launchd runs.
/// Read from macOS's own list of background items, the one Login Items settings shows.
nonisolated struct StartupItem: Identifiable, Hashable, Sendable {
    nonisolated enum Kind: String, CaseIterable, Hashable, Sendable {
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
    let parentURL: URL?
    /// For everyone (UID -2 in macOS's list) rather than this user.
    let isSystemWide: Bool
    /// When its file appeared on the Mac.
    var appeared: Date?
    /// Switched off in launchd itself (`launchctl disable`), which is how Sammy turns one off.
    var isDisabledByLaunchd = false

    /// Part of macOS. Apple's own items carry no developer or team in the list.
    var isApple: Bool { [url, appURL].contains { $0?.path.hasPrefix("/System/") == true } }

    var isSigned: Bool { developer != nil || teamID != nil || isApple }

    /// The name to show: a launchd label like "com.example.daemon" gives way to its app's name.
    var displayName: String {
        guard name.contains("."), !name.contains(" "), let parentName, parentName != developer else { return name }
        return parentName
    }

    /// Off in Login Items settings or in launchd, or never switched on.
    var isOff: Bool { !isEnabled || !isAllowed || isDisabledByLaunchd }

    /// launchd's name for it: the identifier after its type number ("16.com.example.helper").
    var label: String? {
        guard let dot = identifier.firstIndex(of: "."), Int(identifier[..<dot]) != nil else { return nil }
        let label = String(identifier[identifier.index(after: dot)...])
        return AdminCommand.isLaunchLabel(label) ? label : nil
    }

    /// Whether Sammy can turn it off and on: an agent or daemon set up by a plist, the older
    /// way, that Login Items settings hasn't switched off. Login items and the ones an app
    /// manages itself are switched in Login Items settings.
    var canSwitch: Bool {
        guard isLegacy, isAllowed, label != nil, let path = url?.path, path.hasSuffix(".plist") else { return false }
        return kind == .agent || (kind == .daemon && path.hasPrefix("/Library/LaunchDaemons/"))
    }

    /// The app it comes with, for its icon: the parent app, the item itself when it's an app,
    /// or the app its program sits in.
    var appURL: URL? {
        if let parentURL, parentURL.pathExtension == "app" { return parentURL }
        if let url, url.pathExtension == "app" { return url }
        guard let path = executablePath, let range = path.range(of: ".app/") else { return nil }
        return URL(fileURLWithPath: String(path[..<range.lowerBound]) + ".app")
    }
}
