import AppKit
import SwiftUI

/// Set Up This Mac: keep every setting in one file, then put them all back on a fresh Mac, after
/// the review sheet shows what would change.
struct SetUpView: View {
    let model: SettingsModel
    let hasFullDiskAccess: Bool
    @AppStorage(AppPreference.lastSavedSetup) private var lastSaved = 0.0

    var body: some View {
        let setup = model.currentProfile()
        Form {
            if !hasFullDiskAccess {
                Section {
                    FullDiskAccessNote(text: "Safari, TextEdit, and Messages settings are left out until Sammy has Full Disk Access.")
                }
            }
            Section {
                row("Save This Setup", detail: savedDetail(setup), symbol: "square.and.arrow.down") {
                    Button("Save…") { model.isSavingProfile = true }
                        .buttonStyle(.glass)
                        .disabled(!model.hasRead)
                }
            } footer: {
                Text("Keep the file in iCloud Drive or on another disk, so it's still there after you erase this Mac.")
                    .foregroundStyle(.secondary)
            }
            Section {
                row("Set Up from a File", detail: "Shows every change first. Then one password sets them all, and the few that need it wait for a restart.", symbol: "arrow.down.document") {
                    Button("Choose File…") { model.isOpeningProfile = true }
                        .buttonStyle(.glassProminent)
                }
            } footer: {
                Text("The file holds settings only, not your apps, documents, passwords, or Wi-Fi networks. macOS keeps permissions and iCloud services for itself, so those stay up to you.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func savedDetail(_ setup: Profile) -> String {
        guard model.hasRead else { return String(localized: "Reading this Mac's settings…") }
        let count = setup.settings.count
        let what = count == 1
            ? String(localized: "1 setting differs from how macOS comes.")
            : String(localized: "\(count) settings differ from how macOS comes.")
        guard lastSaved > 0 else { return what + " " + String(localized: "Not saved yet.") }
        return what + " " + String(localized: "Last saved \(Date(timeIntervalSinceReferenceDate: lastSaved).formatted(date: .abbreviated, time: .shortened)).")
    }

    private func row(_ title: LocalizedStringKey, detail: String, symbol: String, @ViewBuilder button: () -> some View) -> some View {
        LabeledContent {
            button()
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: symbol)
            }
        }
    }

    /// iCloud Drive, which outlives an erased Mac, when it's on.
    static var suggestedFolder: URL? {
        let drive = URL.homeDirectory.appending(path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
        return FileManager.default.fileExists(atPath: drive.path) ? drive : nil
    }
}
