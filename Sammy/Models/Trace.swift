import Foundation

/// A record macOS keeps of what you've done, which Wipe Traces clears.
nonisolated enum Trace: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    /// Every file downloaded and the page it came from: Launch Services' quarantine log.
    /// Clearing it leaves the downloads themselves, and Gatekeeper's check on them, alone.
    case downloads
    /// Finder's Go › Recent Folders, Go to Folder's history, and recent Move and Copy places.
    case finderRecents
    /// Whatever is copied now.
    case clipboard
    /// Every command typed in Terminal, as zsh and bash save them.
    case terminalHistory
    /// The small pictures Quick Look keeps of files Finder has shown, even deleted ones.
    case previews
    /// What macOS wrote down when an app crashed or hung.
    case crashReports
    /// The Apple menu's Recent Items. Only macOS clears it, from that menu, so this is a guide.
    case recentItems

    var id: Self { self }

    /// Whether Sammy clears it itself.
    var isWipeable: Bool { self != .recentItems }

    /// Whether it's checked before you choose. The ones people may still want start unchecked.
    var isIncludedAtFirst: Bool {
        switch self {
        case .downloads, .finderRecents, .clipboard: true
        case .terminalHistory, .previews, .crashReports, .recentItems: false
        }
    }
}
