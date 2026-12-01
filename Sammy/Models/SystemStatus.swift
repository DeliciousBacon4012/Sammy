import Darwin
import Foundation

/// The Mac's main protections, shown as capsules under the settings list.
nonisolated enum StatusItem: String, CaseIterable, Identifiable, Sendable {
    case fileVault
    case integrityProtection
    case gatekeeper
    case firewall
    case fullDiskAccess
    case account

    var id: String { rawValue }

    /// The setting in the list that changes it, for Show in List.
    var settingID: String? {
        switch self {
        case .gatekeeper: "security.gatekeeper"
        case .firewall: "security.firewall"
        default: nil
        }
    }
}

/// What `fdesetup` and `csrutil` say, and the account type. Gatekeeper and the firewall are
/// settings in the list, so their state comes from the list's own reading.
nonisolated struct SystemStatus: Hashable, Sendable {
    var fileVault: Bool?
    var integrityProtection: Bool?
    var isAdministrator: Bool?

    /// "FileVault is On." or "FileVault is Off.", with a line about encrypting or decrypting
    /// while that's still going.
    static func fileVaultIsOn(_ output: CommandOutput) -> Bool? {
        if output.text.contains("FileVault is On") { return true }
        if output.text.contains("FileVault is Off") { return false }
        return nil
    }

    /// "System Integrity Protection status: enabled." A custom configuration, with only some
    /// protections on, counts as off.
    static func integrityProtectionIsOn(_ output: CommandOutput) -> Bool? {
        let text = output.text.lowercased()
        if text.contains("status: enabled") { return true }
        if text.contains("status: disabled") || text.contains("custom configuration") { return false }
        return nil
    }

    /// Whether the signed-in user is in the admin group, which macOS's password dialog asks for.
    static func currentUserIsAdministrator() -> Bool? {
        let adminGroup = getgrnam("admin").map { Int32(bitPattern: $0.pointee.gr_gid) } ?? 80
        var count: Int32 = 128
        var groups = [Int32](repeating: 0, count: Int(count))
        guard getgrouplist(NSUserName(), Int32(bitPattern: getgid()), &groups, &count) != -1 else { return nil }
        return groups.prefix(Int(count)).contains(adminGroup)
    }
}
