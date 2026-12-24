import Foundation

/// One thing Lock Down does, in the order it does them: the screen locks first, so nobody can
/// use the Mac while the rest takes its time, and apps quit before their disks are ejected.
nonisolated enum LockDownStep: String, CaseIterable, Identifiable, Codable, Sendable {
    case lockScreen
    case quitApps
    case ejectDisks
    case clearClipboard
    case turnOffWiFi
    case turnOffBluetooth

    var id: String { rawValue }

    /// What a new Lock Down does until the user picks.
    static let standard: Set<LockDownStep> = [.clearClipboard, .lockScreen]
}
