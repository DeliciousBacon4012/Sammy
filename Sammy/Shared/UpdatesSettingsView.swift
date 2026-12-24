import SwiftUI

/// Settings › Updates: whether and how often the app looks for a new version, and Check Now.
/// Put it in a page with `settingsPage()`.
struct UpdatesSettingsView: View {
    @Bindable var updater: Updater
    /// What macOS may ask for again after an update, such as "Screen Recording".
    let permission: LocalizedStringResource

    var body: some View {
        SwiftUI.Section {
            Toggle(isOn: $updater.checksAutomatically) {
                Text("Check for updates automatically")
                Text("\(ThisApp.name) looks for a new version in the background and tells you when there is one.")
            }
            Picker("How often", selection: $updater.interval) {
                Text("Every Day").tag(Updater.day)
                Text("Every Week").tag(Updater.week)
                Text("Every Month").tag(Updater.month)
            }
            .disabled(!updater.checksAutomatically)
            Toggle(isOn: $updater.downloadsAutomatically) {
                Text("Download and install automatically")
                Text("A new version is downloaded in the background and installed when \(ThisApp.name) quits.")
            }
            .disabled(!updater.checksAutomatically)
        } header: {
            Text("Automatic Updates")
        } footer: {
            if !updater.isAvailable {
                SettingsNote("This is a test copy, so it doesn't look for updates.")
            }
        }
        .disabled(!updater.isAvailable)

        SwiftUI.Section {
            LabeledContent {
                Button("Check Now") { updater.checkNow() }
                    .disabled(!updater.isAvailable || !updater.canCheck)
            } label: {
                Text("\(ThisApp.name) \(ThisApp.displayVersion)")
                Text(lastChecked)
            }
        } header: {
            Text("This Copy")
        } footer: {
            SettingsNote("Updates come from \(ThisApp.name)'s page on GitHub, and \(ThisApp.name) installs one only if it's signed with \(ThisApp.name)'s key. After an update, macOS may ask again for \(permission), since each release has a new signature.")
        }
    }

    private var lastChecked: String {
        if let waiting = updater.waitingVersion {
            return String(localized: "\(ThisApp.name) \(waiting) is available.")
        }
        guard let date = updater.lastChecked else { return String(localized: "Not checked yet") }
        return String(localized: "Last checked \(date.formatted(.relative(presentation: .named)))")
    }
}

/// "Check for Updates…" in the app menu and the menu bar. When a scheduled check found
/// an update while the app was in the background, it offers that version instead.
struct CheckForUpdatesButton: View {
    let updater: Updater
    var showsSymbol = false

    var body: some View {
        Group {
            if let waiting = updater.waitingVersion {
                if showsSymbol {
                    Button("Update to \(ThisApp.name) \(waiting)…", systemImage: "arrow.down.circle.fill", action: updater.checkNow)
                } else {
                    Button("Update to \(ThisApp.name) \(waiting)…", action: updater.checkNow)
                }
            } else if showsSymbol {
                Button("Check for Updates…", systemImage: "arrow.down.circle", action: updater.checkNow)
            } else {
                Button("Check for Updates…", action: updater.checkNow)
            }
        }
        .disabled(!updater.isAvailable || !updater.canCheck)
    }
}
