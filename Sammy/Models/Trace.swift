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
    /// The Apple menu's Recent Items. Only macOS clears it, from that menu, so this is a guide.
    case recentItems

    var id: Self { self }

    /// Whether Sammy clears it itself.
    var isWipeable: Bool { self != .recentItems }
}
