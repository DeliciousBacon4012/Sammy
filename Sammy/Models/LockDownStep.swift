import Foundation

/// One thing Lock Down does, in the order it does them: apps quit first so their disks can be
/// ejected, and the screen locks last.
nonisolated enum LockDownStep: String, CaseIterable, Identifiable, Codable, Sendable {
    case quitApps
    case ejectDisks
    case clearClipboard
    case turnOffWiFi
    case turnOffBluetooth
    case lockScreen

    var id: String { rawValue }

    /// What a new Lock Down does until the user picks.
    static let standard: Set<LockDownStep> = [.clearClipboard, .lockScreen]
}
