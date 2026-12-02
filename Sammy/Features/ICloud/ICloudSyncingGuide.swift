import AppKit
import SwiftUI

/// What iCloud syncs, as a guide row at the end of the Privacy settings. macOS doesn't let apps
/// read which iCloud services are on, so it says what they send and opens the page that chooses.
nonisolated enum ICloudSyncing {
    /// System Settings › your name › iCloud, where each service is turned on or off.
    static let settings = URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings:icloud")!

    /// Whether the guide belongs in a list searched for `text`.
    static func matches(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || ["icloud", "sync", "advanced data protection", "encrypt"].contains { $0.localizedCaseInsensitiveContains(text) || text.localizedCaseInsensitiveContains($0) }
    }
}

struct ICloudSyncingGuide: View {
    var body: some View {
        HStack(alignment: .top, spacing: Design.spacingM) {
            VStack(alignment: .leading, spacing: Design.spacingXS) {
                Label("What iCloud Syncs", systemImage: "icloud")
                    .font(.headline)
                Text("Passwords, Health, Home, and Siri are always end-to-end encrypted. Photos, Notes, Reminders, Safari bookmarks, iCloud Drive, and backups are too only with Advanced Data Protection; without it Apple can read them. Mail, Contacts, and Calendars never are. macOS doesn't let apps see which services are on.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Design.spacingM)
            Button("Open iCloud Settings…") { NSWorkspace.shared.open(ICloudSyncing.settings) }
                .buttonStyle(.glass)
                .help("Turn iCloud services and Advanced Data Protection on or off")
        }
        .padding(.vertical, Design.spacingXS)
        .accessibilityElement(children: .combine)
    }
}
