import Foundation

/// One setting Sammy can change: what it's called, why you'd change it, how it's shown, and
/// where macOS keeps it. The catalog is plain data; reading and applying live in Services.
nonisolated struct Setting: Identifiable, Hashable, Sendable {
    /// Stable across versions, since profiles and the undo history refer to it.
    let id: String
    let category: Category
    let title: String
    /// What it does and what you give up, in plain words.
    let note: String
    let rating: Rating
    let tags: Set<Tag>
    let control: Control
    let storage: Storage
    /// The value Sammy suggests, or nil for a one-time action.
    let suggested: Value?
    /// What macOS uses when nothing has been set, when that's known. Needed to show a switch
    /// whose key was never written, and to mark what you've changed.
    let macDefault: Value?
    /// Whether the owner's setup script made this change by default, for the starter profile.
    let inOwnerSetup: Bool
    let needs: Needs
    /// Apps that only pick up the change once they're relaunched.
    let relaunches: Set<RelaunchedApp>
    /// Can break things, so it waits in the restart queue instead of applying at once.
    let waitsForRestart: Bool
    /// Why it's no longer listed: macOS stopped reading it. Kept so History can still undo it.
    var retired: String? = nil

    var needsAdmin: Bool { storage.needsAdmin }

    /// A row that guides you to System Settings instead of changing anything itself.
    var isGuide: Bool {
        if case .recipe(.openSettings) = storage { true } else { false }
    }

    /// Whether a switch with this value shows as on. Values are in their stored form, so for a
    /// setting kept as "…Disabled", true means off. Nil for anything but a switch.
    func isOn(_ value: Value) -> Bool? {
        guard case .toggle(let on, _) = control else { return nil }
        return value.matches(on)
    }
}

/// A setting's value, in the type macOS stores it as.
nonisolated enum Value: Hashable, Sendable, Codable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case strings([String])
}

nonisolated enum Rating: String, CaseIterable, Sendable, Codable {
    /// A no-brainer most people would want.
    case recommended
    /// Up to taste; fine either way.
    case optional
    /// Lowers security or can break something. Know why you want it.
    case risky

    var title: String {
        switch self {
        case .recommended: String(localized: "Recommended")
        case .optional: String(localized: "Optional")
        case .risky: String(localized: "Risky")
        }
    }
}

/// What a setting is about. The Filter menu picks several at once.
nonisolated enum Tag: String, CaseIterable, Sendable, Codable {
    case convenience, speed, looks, declutter, privacy, opsec, security, hidden, developer, freesSpace

    var title: String {
        switch self {
        case .convenience: String(localized: "Convenience")
        case .speed: String(localized: "Speed")
        case .looks: String(localized: "Looks")
        case .declutter: String(localized: "Declutter")
        case .privacy: String(localized: "Privacy")
        case .opsec: String(localized: "Opsec")
        case .security: String(localized: "Security")
        case .hidden: String(localized: "Hidden")
        case .developer: String(localized: "Developer")
        case .freesSpace: String(localized: "Frees Space")
        }
    }

    /// What the tag means, for its help text.
    var detail: String {
        switch self {
        case .convenience: String(localized: "Saves clicks or surprises in everyday use.")
        case .speed: String(localized: "Makes the Mac feel quicker: shorter animations and delays.")
        case .looks: String(localized: "Changes how things look.")
        case .declutter: String(localized: "Removes things you don't need to see.")
        case .privacy: String(localized: "Keeps what you do on your Mac.")
        case .opsec: String(localized: "Leaves fewer traces about you or your Mac for others to find.")
        case .security: String(localized: "Protects the Mac and your data.")
        case .hidden: String(localized: "Not in System Settings; normally only Terminal can change it.")
        case .developer: String(localized: "Handy if you write code or work with files a lot.")
        case .freesSpace: String(localized: "Frees disk space.")
        }
    }

    var symbol: String {
        switch self {
        case .convenience: "hand.thumbsup"
        case .speed: "hare"
        case .looks: "paintbrush"
        case .declutter: "sparkles"
        case .privacy: "hand.raised"
        case .opsec: "eye.slash"
        case .security: "lock.shield"
        case .hidden: "terminal"
        case .developer: "chevron.left.forwardslash.chevron.right"
        case .freesSpace: "internaldrive"
        }
    }
}

/// How a setting is shown and changed.
nonisolated enum Control: Hashable, Sendable {
    /// On and off, with the stored value for each. Titles read as what "on" means.
    case toggle(on: Value, off: Value)
    /// One of several values. `allowsOther` lets you type your own too.
    case choice([Choice], allowsOther: Bool)
    case number(range: ClosedRange<Double>, step: Double, unit: NumberUnit)
    case text(TextKind)
    /// Something done once, like clearing the Dock, with its button's title.
    case action(button: String)
}

nonisolated struct Choice: Hashable, Sendable {
    let value: Value
    let label: String

    init(_ value: Value, _ label: String) {
        self.value = value
        self.label = label
    }
}

nonisolated enum NumberUnit: Hashable, Sendable {
    case seconds
    case points

    /// Points are whole numbers; seconds aren't.
    var isWhole: Bool { self == .points }
}

nonisolated enum TextKind: Hashable, Sendable {
    case folder
    /// A date format pattern, like "EEE d MMM HH:mm".
    case dateFormat
    /// A name for the Mac on networks: letters, digits, and hyphens.
    case computerName
    /// A line of text for others to read; empty removes it.
    case message
}

/// What a setting needs besides the change itself.
nonisolated struct Needs: OptionSet, Hashable, Sendable {
    let rawValue: Int

    /// The app needs Full Disk Access to read or change it (Safari's settings, a few others).
    static let fullDiskAccess = Needs(rawValue: 1 << 0)
    /// Only fully applies after logging out and back in.
    static let logout = Needs(rawValue: 1 << 1)
    /// Can't be undone by Sammy, like deleting an app.
    static let cannotUndo = Needs(rawValue: 1 << 2)
    /// macOS asks for your own login password to change it.
    static let loginPassword = Needs(rawValue: 1 << 3)
}

/// Apps and system processes that re-read their settings only when they start.
nonisolated enum RelaunchedApp: String, CaseIterable, Hashable, Sendable {
    case dock = "Dock"
    case finder = "Finder"
    case systemUIServer = "SystemUIServer"
    case controlCenter = "ControlCenter"
    case sharingd = "sharingd"
    case safari = "Safari"
    case textEdit = "TextEdit"
    case terminal = "Terminal"
    case activityMonitor = "Activity Monitor"
    case messages = "Messages"
    case music = "Music"
    case diskUtility = "Disk Utility"
    case photos = "Photos"
    /// Draws desktop widgets, Stage Manager, and window tiling.
    case windowManager = "WindowManager"

    /// Regular apps are never quit for you, since they may hold unsaved work; Sammy offers to
    /// reopen them. The rest are system processes that relaunch the moment they quit.
    var isRegularApp: Bool {
        bundleIdentifier != nil
    }

    var bundleIdentifier: String? {
        switch self {
        case .dock, .finder, .systemUIServer, .controlCenter, .sharingd, .windowManager: nil
        case .safari: "com.apple.Safari"
        case .textEdit: "com.apple.TextEdit"
        case .terminal: "com.apple.Terminal"
        case .activityMonitor: "com.apple.ActivityMonitor"
        case .messages: "com.apple.MobileSMS"
        case .music: "com.apple.Music"
        case .diskUtility: "com.apple.DiskUtility"
        case .photos: "com.apple.Photos"
        }
    }
}
