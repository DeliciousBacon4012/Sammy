import SwiftUI

/// The Settings window's tabs. Each tool adds its tab once it's built.
enum SettingsTab: String {
    case general, menuBar, cleanUp, security, networkWatch, updates, advanced
}

/// Sammy's own Settings window (⌘,), laid out like Billy's: tabs in the
/// toolbar and one fixed size, so switching never jumps the window. It reopens on the last tab.
struct AppSettingsView: View {
    @Bindable var apps: AppsModel
    @Bindable var orphans: OrphansModel
    let loginItem: LoginItem
    let virusTotal: VirusTotalModel
    let watch: FolderWatchModel
    let network: NetworkWatchModel
    let updater: Updater
    /// Sammy's lines in Troubleshooting's summary.
    let summary: @MainActor () -> [String]
    @AppStorage(AppPreference.settingsTab) private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: .general) {
                GeneralTab(loginItem: loginItem)
                    .closesOnEscape()
            }
            Tab("Menu Bar", systemImage: "menubar.rectangle", value: .menuBar) {
                MenuBarTab()
                    .closesOnEscape()
            }
            Tab("Clean Up", systemImage: "shippingbox", value: .cleanUp) {
                CleanUpTab(apps: apps, orphans: orphans)
                    .closesOnEscape()
            }
            Tab("Security", systemImage: "checkmark.shield", value: .security) {
                SecurityTab(virusTotal: virusTotal, watch: watch)
                    .closesOnEscape()
            }
            Tab("Network Watch", systemImage: "antenna.radiowaves.left.and.right", value: .networkWatch) {
                NetworkWatchTab(network: network)
                    .closesOnEscape()
            }
            Tab("Updates", systemImage: "arrow.down.circle", value: .updates) {
                UpdatesSettingsView(updater: updater, permission: "Full Disk Access")
                    .settingsPage()
                    .closesOnEscape()
            }
            Tab("Advanced", systemImage: "gearshape.2", value: .advanced) {
                AdvancedTab(summary: summary)
                    .closesOnEscape()
            }
        }
        .capsuleControls()
    }
}

private struct GeneralTab: View {
    let loginItem: LoginItem
    @AppStorage(AppPreference.showsRecommendations) private var showsRecommendations = true
    @AppStorage(AppPreference.showsNotes) private var showsNotes = true
    @AppStorage(AppPreference.showsTags) private var showsTags = true
    @AppStorage(AppPreference.readsWhenActive) private var readsWhenActive = true
    @AppStorage(AppPreference.dockBadge) private var showsDockBadge = true

    var body: some View {
        Group {
            Section {
                Toggle(isOn: Binding(get: { loginItem.isEnabled }, set: { loginItem.setEnabled($0) })) {
                    Text("Open Sammy at login")
                    if loginItem.needsApproval {
                        Text("Waiting for your OK in Login Items.")
                    }
                }
                if loginItem.needsApproval {
                    Button("Open Login Items Settings…") { loginItem.openLoginItemsSettings() }
                        .buttonStyle(.glass)
                }
                LabeledContent {
                    ShowWelcomeButton(title: "Show Welcome Again")
                } label: {
                    Text("Permissions")
                    Text("What Sammy needs from macOS, with each one's status and where to turn it on.")
                }
            }

            Section("Settings List") {
                Toggle(isOn: $showsRecommendations) {
                    Text("Show the recommended setting")
                    Text("\u{201C}Recommended: Off\u{201D} under each control, with a Use button when your Mac differs.")
                }
                Toggle(isOn: $showsNotes) {
                    Text("Show what each setting does")
                    Text("The note under each title, and what you give up.")
                }
                Toggle(isOn: $showsTags) {
                    Text("Show tags")
                    Text("Privacy, Speed, Declutter, and the rest, beside each rating.")
                }
                Toggle(isOn: $readsWhenActive) {
                    Text("Read settings again when Sammy comes to the front")
                    Text("Catches changes made in System Settings or Terminal in the meantime.")
                }
            }

            Section("Dock Icon") {
                Toggle(isOn: $showsDockBadge) {
                    Text("Count changes that aren't applied yet")
                    Text("A badge on Sammy's Dock icon, so they aren't forgotten.")
                }
            }

            Section("Feedback") {
                HapticsToggle()
            }
        }
        .settingsPage()
        .onAppear { loginItem.refresh() }
        .alert("Couldn't Change Login Items", isPresented: Binding(get: { loginItem.errorMessage != nil }, set: { if !$0 { loginItem.errorMessage = nil } })) {
            Button("OK") { loginItem.errorMessage = nil }
        } message: {
            Text(loginItem.errorMessage ?? "")
        }
    }
}

private struct MenuBarTab: View {
    @AppStorage(AppPreference.showsMenuBarIcon) private var showsIcon = true
    @AppStorage(AppPreference.menuBarAlerts) private var showsAlerts = true

    var body: some View {
        Group {
            Section {
                Toggle(isOn: $showsIcon) {
                    Text("Show Sammy in the menu bar")
                    Text("See what's waiting, undo the last change, and open Sammy. Closing the window keeps Sammy running, here or in the Dock; ⌘Q quits.")
                }
                Toggle(isOn: $showsAlerts) {
                    Text("Mark the icon when changes wait")
                    Text("An orange badge while changes need a password or a restart.")
                }
                .disabled(!showsIcon)
            }
        }
        .settingsPage()
    }
}

private struct CleanUpTab: View {
    @Bindable var apps: AppsModel
    @Bindable var orphans: OrphansModel
    @State private var confirmsForget = false
    @AppStorage(AppPreference.largeFileSize) private var largeFileSize = Int(LargeFiles.defaultSmallest)
    @AppStorage(AppPreference.oldFileAge) private var oldFileAge = LargeFiles.defaultAge

    var body: some View {
        Group {
            Section("Leftovers") {
                LevelSlider(levels: Strictness.allCases, selection: $apps.strictness, name: \.title) {
                    Text("How hard to look")
                    Text(apps.strictness.detail)
                }
            }

            Section("Applications") {
                Toggle(isOn: $apps.showsAppleApps) {
                    Text("Show Apple's apps")
                    Text("Pages, iMovie, and the other apps Apple makes that live in Applications.")
                }
                Toggle(isOn: $orphans.watchesForRemovedApps) {
                    Text("Offer to clean up after an app is removed")
                    Text("When an app leaves Applications, Sammy shows what it left behind, in the menu bar and in a notification. Works while Sammy is open.")
                }
            }

            Section("Large & Old Files") {
                Picker(selection: $largeFileSize) {
                    ForEach(LargeFiles.sizeChoices, id: \.self) { size in
                        Text(size.formatted(.byteCount(style: .file))).tag(Int(size))
                    }
                } label: {
                    Text("Smallest file listed")
                    Text("Files this big or bigger are listed, biggest first.")
                }
                Picker(selection: $oldFileAge) {
                    Text("3 Months").tag(90)
                    Text("6 Months").tag(180)
                    Text("1 Year").tag(365)
                    Text("2 Years").tag(730)
                } label: {
                    Text("Old means unopened for")
                    Text("Old files are marked, and Old Files Only lists just them.")
                }
            }

            Section("Removed") {
                LabeledContent {
                    Button("Forget…") { confirmsForget = true }
                        .disabled(apps.removals.isEmpty)
                        .buttonStyle(.glass)
                } label: {
                    Text("Put Back list")
                    Text(apps.removals.isEmpty
                        ? String(localized: "Nothing to put back.")
                        : String(localized: "\(apps.removals.count) removals can be put back from the Applications toolbar."))
                }
                .confirmationDialog("Forget what Sammy moved to the Trash?", isPresented: $confirmsForget) {
                    Button("Forget", role: .destructive) { Task { await apps.forgetRemovals() } }
                } message: {
                    Text("Everything stays in the Trash, but Sammy can no longer put it back for you. Finder can still put back what it moved itself.")
                }
            }
        }
        .settingsPage()
        .task { await apps.loadRemovals() }
    }
}

/// VirusTotal with the user's own key, kept in the Keychain. Only fingerprints are sent.
private struct SecurityTab: View {
    let virusTotal: VirusTotalModel
    @Bindable var watch: FolderWatchModel
    @State private var key = ""
    @State private var refused = false

    var body: some View {
        Group {
            Section {
                Toggle("Check new apps and downloads for malware", isOn: $watch.isOn)
                Toggle("Tell me when something new starts at login", isOn: $watch.alertsNewJobs)
                    .disabled(!watch.isOn)
                if watch.isOn {
                    LabeledContent("Watching") {
                        Text(watchedNames)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Checked Since Opening") {
                        Text(watch.checkedCount, format: .number)
                            .rollingNumber(watch.checkedCount)
                    }
                }
            } header: {
                Text("Watching")
            } footer: {
                Text(watchingNote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                if virusTotal.hasKey {
                    LabeledContent("API Key") {
                        HStack(spacing: Design.spacingS) {
                            Text("In the Keychain")
                                .foregroundStyle(.secondary)
                                .fixedSize()
                            Button("Remove") { virusTotal.removeKey() }
                                .buttonStyle(.glass)
                        }
                    }
                } else {
                    LabeledContent("API Key") {
                        HStack(spacing: Design.spacingS) {
                            SecureField("API Key", text: $key, prompt: Text("64 letters and digits"))
                                .labelsHidden()
                                .onSubmit(save)
                            Button("Save", action: save)
                                .disabled(key.isEmpty)
                                .buttonStyle(.glass)
                        }
                    }
                }
            } header: {
                Text("VirusTotal")
            } footer: {
                VStack(alignment: .leading, spacing: Design.spacingXS) {
                    Text("With your own free key, Sammy can ask VirusTotal how many malware scanners flag a file. It sends only the file's SHA-256 fingerprint, never the file. A free key allows 4 lookups a minute and 500 a day.")
                    if refused {
                        Text("That doesn't look like a VirusTotal key, or the Keychain didn't take it.")
                            .foregroundStyle(.red)
                    }
                    Link("Get a Free Key…", destination: URL(string: "https://www.virustotal.com/gui/my-apikey")!)
                }
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .settingsPage()
    }

    private var watchedNames: String {
        var seen = Set<String>()
        let names = (watch.watched.checked + watch.watched.launch).map { FileManager.default.displayName(atPath: $0.path) }
        return names.filter { seen.insert($0).inserted }.formatted(.list(type: .and))
    }

    private var watchingNote: String {
        var note = String(localized: "While Sammy runs, programs, scripts, archives, and installers that arrive are checked against XProtect's rules, and you're told if one matches. Sammy sees a file after it lands; it can't stop one from opening.")
        if watch.isOn, !watch.watched.checked.contains(where: { $0.lastPathComponent == "Downloads" }) {
            note += " " + String(localized: "Downloads is watched once Sammy has Full Disk Access.")
        }
        return note
    }

    private func save() {
        refused = !virusTotal.saveKey(key)
        if !refused { key = "" }
    }
}

/// Advanced: Troubleshooting, the same in Billy, Sammy, and Manny.
private struct AdvancedTab: View {
    let summary: @MainActor () -> [String]
    @AppStorage(HangDetector.key) private var logsSlowMoments = ThisApp.isDebugBuild

    var body: some View {
        TroubleshootingSection(details: summary, logsSlowMoments: $logsSlowMoments)
            .settingsPage()
    }
}
