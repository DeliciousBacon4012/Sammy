import AppKit
import OSLog
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Advanced › Troubleshooting, the same in every app: a summary to paste into a bug
/// report, the log, the data folder, and starting over. Sizes and logged errors are read in the
/// background, only while the pane is open.
struct TroubleshootingSection: View {
    /// The app's own state for the summary, one line each. Counts and switches only: no file
    /// names, keys, or anything the person made.
    var details: @MainActor () -> [String] = { [] }
    /// The app's switch for logging slow moments.
    @Binding var logsSlowMoments: Bool
    /// Copies the summary, for an app with a clipboard of its own to go through.
    var copy: @MainActor (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// Returns every preference to its default, and what that leaves alone. Nil leaves the row out.
    var reset: (note: LocalizedStringKey, action: @MainActor () -> Void)?

    @State private var problems: [Diagnostics.Problem] = []
    @State private var dataSize: Int64?
    @State private var copiedSummary = false
    @State private var isConfirmingReset = false

    var body: some View {
        SwiftUI.Section {
            LabeledContent {
                HStack(spacing: Design.spacingS) {
                    Button(copiedSummary ? "Copied" : "Copy Summary", action: copySummary)
                    Button("Save Log…", action: saveLog)
                }
            } label: {
                Text("Report a problem")
                Text(problems.isEmpty
                    ? String(localized: "No errors since launch.")
                    : String(localized: "\(problems.count) errors since launch."))
            }
            Toggle(isOn: $logsSlowMoments) {
                Text("Log slow moments")
                Text("Notes each time \(ThisApp.name) stops answering for a tenth of a second.")
            }
            LabeledContent("Data folder") {
                HStack(spacing: Design.spacingS) {
                    if let dataSize {
                        Text(dataSize, format: .byteCount(style: .file))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .transition(.opacity)
                    }
                    Button("Show in Finder", action: showDataFolder)
                }
                .animation(.response, value: dataSize)
            }
            if let reset {
                LabeledContent {
                    Button("Reset All Settings…", role: .destructive) { isConfirmingReset = true }
                        .confirmationDialog("Reset all settings?", isPresented: $isConfirmingReset) {
                            Button("Reset", role: .destructive) { reset.action() }
                        } message: {
                            Text(reset.note)
                        }
                } label: {
                    Text("Settings")
                    Text("Every preference returns to its default.")
                }
            }
        } header: {
            Text("Troubleshooting")
        } footer: {
            SettingsNote("The summary leaves out file names and anything you made. Nothing is sent anywhere.")
        }
        .task {
            problems = await Task.detached(priority: .utility) { Diagnostics.recentProblems() }.value
            dataSize = await Task.detached(priority: .utility) { Diagnostics.size(of: ThisApp.dataFolder) }.value
        }
        .onChange(of: logsSlowMoments) { HangDetector.setEnabled(logsSlowMoments) }
    }

    private func copySummary() {
        let recent = problems.prefix(10).map { "  [\($0.category)] \($0.message)" }
        let lines = Diagnostics.systemSummary() + Diagnostics.displaySummary() + details()
            + ["Errors since launch \(problems.count)"]
            + (recent.isEmpty ? [] : ["Latest errors:"] + recent)
        copy(lines.joined(separator: "\n"))
        withAnimation(.pop) { copiedSummary = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.pop) { copiedSummary = false }
        }
    }

    private func saveLog() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(ThisApp.name) Log.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task.detached(priority: .userInitiated) {
            do {
                try Data(Diagnostics.logText().utf8).write(to: url, options: .atomic)
            } catch {
                Log.app.error("Saving the log failed: \(error.logCode, privacy: .public)")
            }
        }
    }

    private func showDataFolder() {
        try? FileManager.default.createDirectory(at: ThisApp.dataFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([ThisApp.dataFolder])
    }
}

/// Settings › General › Feedback: the trackpad's taps.
struct HapticsToggle: View {
    @AppStorage(Haptics.key) private var haptics = true

    var body: some View {
        Toggle(isOn: $haptics) {
            Text("Haptic feedback")
            Text("Small trackpad taps when something snaps into place or reaches its limit.")
        }
    }
}
