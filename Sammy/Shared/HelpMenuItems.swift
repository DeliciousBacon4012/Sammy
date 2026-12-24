import AppKit
import SwiftUI

/// The Help menu, the same in every app: the welcome again, Troubleshooting in Settings, and the
/// app's page on GitHub.
struct HelpMenuItems: View {
    let showWelcome: @MainActor () -> Void
    /// Chooses the pane with `TroubleshootingSection`; Settings opens after it.
    let selectTroubleshooting: @MainActor () -> Void
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Welcome to \(ThisApp.name)") { showWelcome() }
        Button("Troubleshooting…") {
            selectTroubleshooting()
            NSApp.activate()
            openSettings()
        }
        Divider()
        if let website = ThisApp.website {
            Link("\(ThisApp.name) on GitHub", destination: website)
        }
    }
}
