import Foundation

/// Where macOS keeps a setting.
nonisolated enum Storage: Hashable, Sendable {
    /// One preferences key, written with the control's value as is.
    case preference(PreferenceKey)
    /// Settings spread over several keys, or changed by a command. Each has its own code.
    case recipe(Recipe)

    var needsAdmin: Bool {
        switch self {
        case .preference(let key): key.scope == .system
        case .recipe(let recipe): recipe.needsAdmin
        }
    }

    /// A key in an app's preferences, for the current user.
    static func user(_ domain: String, _ key: String) -> Storage {
        .preference(PreferenceKey(domain: domain, key: key, scope: .user))
    }

    /// A key every app reads (`defaults write -g`).
    static func global(_ key: String) -> Storage {
        user(PreferenceKey.globalDomain, key)
    }

    /// A key kept for this Mac only (`defaults -currentHost`).
    static func host(_ domain: String, _ key: String) -> Storage {
        .preference(PreferenceKey(domain: domain, key: key, scope: .currentHost))
    }

    /// A key in a system-wide preferences file, which needs admin rights to change.
    static func system(_ path: String, _ key: String) -> Storage {
        .preference(PreferenceKey(domain: path, key: key, scope: .system))
    }
}

nonisolated struct PreferenceKey: Hashable, Sendable, Codable {
    /// What `defaults` calls NSGlobalDomain or `-g`.
    static let globalDomain = "NSGlobalDomain"

    /// An app's domain, like com.apple.dock, or a file path for system preferences.
    let domain: String
    let key: String
    let scope: Scope

    nonisolated enum Scope: Hashable, Sendable, Codable {
        case user
        case currentHost
        /// In /Library/Preferences, shared by every user.
        case system
    }
}

/// The settings that aren't one preferences key: several keys that change together, or
/// commands. Each case is read and written by its own code, with tests.
nonisolated enum Recipe: Hashable, Sendable {
    /// Empties the Dock's apps and folders; Finder and the Trash stay.
    case dockClearApps
    /// Sets all four hot corners to do nothing.
    case hotCornersOff
    /// The two keys behind the expanded Save dialog.
    case expandedSaveDialog
    /// The two keys behind the expanded Print dialog.
    case expandedPrintDialog
    /// New Finder windows open the Home folder instead of Recents.
    case finderNewWindowsHome
    /// Shows or hides ~/Library in Finder.
    case libraryFolderVisible
    /// Now Playing, Bluetooth, Sound, AirDrop, Display, Focus, Stage Manager, and Screen
    /// Mirroring icons in the menu bar.
    case controlCenterIcons
    /// The clock's 24-hour, seconds, weekday, and date switches.
    case clockDetails
    /// Creates the folder if needed and points screenshots at it.
    case screenshotFolder
    /// The built-in trackpad and a Magic Trackpad keep separate copies of these.
    case trackpadClickPressure
    case tapToClick
    case threeFingerDrag
    case startupChime
    case siri
    case handoff
    /// Ask for the password the moment the screen locks.
    case screenLockImmediately
    case firewall
    case stealthMode
    /// Security responses and system data files, not full macOS upgrades.
    case autoSecurityUpdates
    /// Mac Analytics and sharing crash reports with app developers.
    case shareAnalytics
    case gatekeeper
    /// SSH.
    case remoteLogin
    /// The computer name, local host name, and host name together.
    case computerName
    case wakeForNetwork
    case wifiDNS
    case safariDevelopMenu
    /// Opens and saves plain text as UTF-8.
    case textEditUTF8
    case activityMonitorSortsByCPU
    case deleteApp(AppleApp)
    /// Opens a page of System Settings, for settings scripts can't change reliably.
    case openSettings(SettingsPane)
    /// Removes automatic login and its stored password.
    case disableAutoLogin
    /// Mouse acceleration: off is a scaling of -1; on is any other value, the speed you set.
    case mouseAcceleration
    /// The firewall refuses every incoming connection, even to sharing services.
    case firewallBlockAll
    case sharingService(SharingService)
    case remoteAppleEvents
    case printerSharing
    case contentCaching
    /// Home Sharing and sharing media with guests, in Music and TV.
    case mediaSharing
    /// A switch in the power settings, for every power source.
    case power(PowerSetting)

    var needsAdmin: Bool {
        switch self {
        case .startupChime, .firewall, .stealthMode, .autoSecurityUpdates, .shareAnalytics, .gatekeeper,
             .remoteLogin, .computerName, .wakeForNetwork, .wifiDNS, .deleteApp, .firewallBlockAll,
             .sharingService, .remoteAppleEvents, .printerSharing, .contentCaching, .power, .disableAutoLogin:
            true
        default:
            false
        }
    }
}

/// Pages of System Settings that a guide row opens.
nonisolated enum SettingsPane: String, Hashable, Sendable, Codable {
    case wifi = "com.apple.wifi-settings-extension"
    case notifications = "com.apple.Notifications-Settings.extension"

    var url: URL? { URL(string: "x-apple.systempreferences:\(rawValue)") }
}

/// Power settings that `pmset` switches on and off.
nonisolated enum PowerSetting: String, CaseIterable, Hashable, Sendable, Codable {
    /// Wakes now and then while asleep to fetch mail, iCloud, and updates.
    case powerNap = "powernap"
    /// Keeps network connections open during sleep.
    case tcpKeepAlive = "tcpkeepalive"
    /// Forgets the FileVault key when a sleeping Mac goes into standby, so waking needs the password.
    case destroyFVKeyOnStandby = "destroyfvkeyonstandby"

    /// What it is when `pmset -g` leaves it out, which it does for this one while it's off.
    var whenUnlisted: Bool? { self == .destroyFVKeyOnStandby ? false : nil }
}

/// Sharing services that run as system daemons, on while loaded.
nonisolated enum SharingService: String, CaseIterable, Hashable, Sendable, Codable {
    case screenSharing = "com.apple.screensharing"
    case fileSharing = "com.apple.smbd"

    var label: String { rawValue }
    var plist: String { "/System/Library/LaunchDaemons/\(rawValue).plist" }
}

/// Apple apps that come with the Mac but live in /Applications, so they can be deleted and
/// downloaded again from the App Store.
nonisolated enum AppleApp: String, CaseIterable, Hashable, Sendable, Codable {
    case garageBand, iMovie, keynote, pages, numbers

    var name: String {
        switch self {
        case .garageBand: "GarageBand"
        case .iMovie: "iMovie"
        case .keynote: "Keynote"
        case .pages: "Pages"
        case .numbers: "Numbers"
        }
    }

    /// Everything deleting it removes. GarageBand's sound library is several gigabytes.
    var paths: [String] {
        switch self {
        case .garageBand:
            ["/Applications/GarageBand.app", "/Library/Application Support/GarageBand", "/Library/Audio/Apple Loops"]
        default:
            ["/Applications/\(name).app"]
        }
    }
}
