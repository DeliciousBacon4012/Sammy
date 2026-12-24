import SwiftUI

/// Privacy › Wipe Traces: each trace with what it holds, a switch to include it, the schedule,
/// and Wipe Now on the bar.
struct TracesView: View {
    @Bindable var model: TracesModel
    @State private var confirming = false
    @Namespace private var glass

    var body: some View {
        Form {
            Section {
                ForEach(Trace.allCases) { trace in
                    row(trace)
                }
            } header: {
                Text("Traces")
            } footer: {
                Text("Wiping can't be undone. Your downloads and other files stay; only the records of them go.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("Wipe Automatically", selection: $model.schedule) {
                    ForEach(WipeSchedule.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text(scheduleNote)
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("Clear Copied Passwords", selection: Bindable(model.clipboard).delay) {
                    ForEach(PasswordClearing.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Works with password managers that mark what they copy as private, while Sammy is open or in the menu bar. Sammy never reads what you copied.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .safeAreaBar(edge: .bottom, spacing: 0) { bar }
        .startOnce(unless: model.hasRead) { await model.read() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await model.read() }
                } label: {
                    Label("Read Again", systemImage: "arrow.clockwise")
                }
                .help("Count the traces again")
            }
        }
        .confirmationDialog("Wipe the Checked Traces?", isPresented: $confirming) {
            Button("Wipe", role: .destructive) {
                Task { await model.wipe() }
            }
        } message: {
            Text(confirmation)
        }
    }

    @ViewBuilder
    private func row(_ trace: Trace) -> some View {
        if trace.isWipeable {
            Toggle(isOn: Binding(
                get: { model.included.contains(trace) },
                set: { if $0 { model.included.insert(trace) } else { model.included.remove(trace) } }
            )) {
                Text(Self.title(trace))
                Text(detail(trace))
            }
        } else {
            LabeledContent {
                Image(systemName: "apple.logo")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            } label: {
                Text(Self.title(trace))
                Text(detail(trace))
            }
        }
    }

    static func title(_ trace: Trace) -> String {
        switch trace {
        case .downloads: String(localized: "Download Log")
        case .finderRecents: String(localized: "Finder's Recent Places")
        case .clipboard: String(localized: "Clipboard")
        case .terminalHistory: String(localized: "Terminal History")
        case .previews: String(localized: "File Previews")
        case .crashReports: String(localized: "Crash Reports")
        case .recentItems: String(localized: "Recent Items")
        }
    }

    /// What it is, after how much it holds when that's known.
    private func detail(_ trace: Trace) -> String {
        let note = switch trace {
        case .downloads: String(localized: "Every file downloaded and the page it came from.")
        case .finderRecents: String(localized: "Go › Recent Folders, Go to Folder's history, and recent Move and Copy places. Finder restarts to forget them.")
        case .clipboard: String(localized: "Whatever is copied now. Sammy never reads it.")
        case .terminalHistory: String(localized: "Every command you typed. Close open Terminal windows first, or they save theirs again.")
        case .previews: String(localized: "Small pictures of files you've looked at in Finder, which can outlast the files. They come back as you browse.")
        case .crashReports: String(localized: "What macOS wrote down when an app crashed or hung, with the app's name and the time.")
        case .recentItems: String(localized: "The Apple menu's recent apps, documents, and servers. Only macOS clears these: choose Apple menu › Recent Items › Clear Menu.")
        }
        guard let count = model.counts[trace] else { return note }
        let amount = switch trace {
        case .downloads: count == 1 ? String(localized: "1 download") : String(localized: "\(count) downloads")
        case .terminalHistory: count == 1 ? String(localized: "1 command") : String(localized: "\(count) commands")
        case .crashReports: count == 1 ? String(localized: "1 report") : String(localized: "\(count) reports")
        default: count == 1 ? String(localized: "1 entry") : String(localized: "\(count) entries")
        }
        return amount + " · " + note
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: model.isWiping || !model.hasRead)
                    .glassEffectID("summary", in: glass)
                Spacer(minLength: Design.spacingS)
                Button("Wipe Now…") { confirming = true }
                    .buttonStyle(.glassProminent)
                    .disabled(model.isWiping || model.wipeable.isEmpty)
                    .glassEffectID("wipe", in: glass)
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    private var summary: String {
        if model.isWiping { return String(localized: "Wiping…") }
        if !model.hasRead { return String(localized: "Counting…") }
        if !model.failed.isEmpty {
            let names = model.failed.sorted { $0.rawValue < $1.rawValue }.map(Self.title).formatted(.list(type: .and))
            return String(localized: "Couldn't wipe \(names)")
        }
        if model.total > 0 { return model.total == 1 ? String(localized: "1 record") : String(localized: "\(model.total) records") }
        if let wiped = model.lastWiped { return String(localized: "Wiped \(wiped.formatted(.relative(presentation: .named)))") }
        return String(localized: "Nothing recorded")
    }

    private var confirmation: String {
        let names = Trace.allCases.filter(model.wipeable.contains).map(Self.title).formatted(.list(type: .and))
        let finder = model.wipeable.contains(.finderRecents) ? " " + String(localized: "Finder restarts, closing its windows.") : ""
        return String(localized: "\(names) will be cleared. This can't be undone.") + finder
    }

    private var scheduleNote: String {
        guard model.schedule != .never else {
            return String(localized: "Wipe Now clears the checked traces whenever you like.")
        }
        let last = model.lastWiped.map { " " + String(localized: "Last wiped \($0.formatted(.relative(presentation: .named))).") } ?? ""
        return String(localized: "Sammy wipes the checked traces while it's open or in the menu bar, except Finder's recent places, which need Finder to restart.") + last
    }
}
