import AppKit
import SwiftUI

/// Security › Processes: Activity Monitor with judgment. Every process, who signed it, what
/// started it, and what it uses, with the ones that break a rule flagged.
struct ProcessesView: View {
    @Bindable var model: ProcessesModel
    let quarantine: QuarantineModel
    @State private var selection = Set<pid_t>()
    @State private var sortOrder = [KeyPathComparator(\RunningProcess.cpuKey, order: .reverse)]
    @State private var forceQuitting: RunningProcess?
    @State private var quarantining: QuarantineTarget?
    @State private var inspecting: InspectedApp?
    @Namespace private var glass

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.hasRead { bar }
            }
            .navigationSubtitle(subtitle)
            .searchable(text: $model.search, placement: .toolbar, prompt: "Name, Path, or PID")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Show", selection: $model.filter) {
                        ForEach(ProcessesModel.Filter.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .help("Show every process, only yours, or only the ones worth a look")
                }
                ToolbarItem(placement: .primaryAction) {
                    QuarantineToolbarButton(model: quarantine)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        selected.forEach { model.quit($0, force: false) }
                    } label: {
                        Label("Quit", systemImage: "xmark.circle")
                    }
                    .disabled(selected.isEmpty || !selected.allSatisfy(model.canQuit))
                    .help("Ask the selected processes to quit, the way they would from their own menu")
                }
            }
            .task {
                model.start()
            }
            .onDisappear { model.stop() }
            .confirmationDialog(
                forceQuitting.map { String(localized: "Force quit \($0.name)?") } ?? "",
                isPresented: Binding(get: { forceQuitting != nil }, set: { if !$0 { forceQuitting = nil } }),
                presenting: forceQuitting
            ) { process in
                Button("Force Quit", role: .destructive) { model.quit(process, force: true) }
            } message: { _ in
                Text("It stops at once, without saving anything.")
            }
            .quarantineDialog($quarantining, model: quarantine) { _ in }
            .sheet(item: $inspecting) { AppIntelligenceSheet(app: $0.url) }
            .alert("Couldn't Quit", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
    }

    private var selected: [RunningProcess] {
        model.processes.filter { selection.contains($0.pid) }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasRead {
            ProgressView("Reading Processes…")
        } else if model.shown.isEmpty {
            ContentUnavailableView {
                Label(model.filter == .flagged && model.search.isEmpty ? "Nothing Worth a Look" : "No Processes", systemImage: "checkmark.shield")
                    .bounceOnAppear()
            } description: {
                Text(model.filter == .flagged && model.search.isEmpty
                    ? "Every running program is Apple's, or signed by a developer Apple notarized."
                    : "No process matches.")
            }
        } else {
            table
        }
    }

    private var table: some View {
        let rows = model.shown.sorted(using: sortOrder)
        return Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { process in
                ProcessNameCell(process: process)
            }
            .width(min: 180, ideal: 240)
            TableColumn("CPU", value: \.cpuKey) { process in
                Text(process.cpu.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—")
                    .monospacedDigit()
                    .foregroundStyle(process.cpu == nil ? .tertiary : .primary)
            }
            .width(min: 50, ideal: 60)
            TableColumn("Memory", value: \.memoryKey) { process in
                Text(process.memory.map { Int64($0).formatted(.byteCount(style: .memory)) } ?? "—")
                    .monospacedDigit()
                    .foregroundStyle(process.memory == nil ? .tertiary : .primary)
            }
            .width(min: 70, ideal: 85)
            TableColumn("Network", value: \.networkKey) { process in
                Text(networkText(process))
                    .monospacedDigit()
                    .foregroundStyle(process.receiving == nil ? .tertiary : .primary)
            }
            .width(min: 120, ideal: 170)
            TableColumn("Signed By", value: \.signerKey) { process in
                Text(signerText(process))
                    .foregroundStyle(process.signer.isSigned ? .primary : .secondary)
                    .lineLimit(1)
            }
            .width(min: 90, ideal: 140)
            TableColumn("Opened By", value: \.parentName) { process in
                Text(process.parentName)
                    .lineLimit(1)
            }
            .width(min: 70, ideal: 100)
            TableColumn("User", value: \.user) { process in
                Text(process.user)
                    .lineLimit(1)
            }
            .width(min: 50, ideal: 70)
            TableColumn("PID", value: \.pid) { process in
                Text(String(process.pid))
                    .monospacedDigit()
            }
            .width(min: 45, ideal: 55)
        }
        .contextMenu(forSelectionType: pid_t.self) { pids in
            menu(for: model.processes.filter { pids.contains($0.pid) })
        }
    }

    @ViewBuilder
    private func menu(for processes: [RunningProcess]) -> some View {
        if let process = processes.first, processes.count == 1 {
            if let path = process.path {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: process.appPath ?? path)]) }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                }
                Button("What It Does…") { inspecting = InspectedApp(url: URL(fileURLWithPath: process.appPath ?? path)) }
            }
            if !process.rules.isEmpty, let path = process.path, FileManager.default.fileExists(atPath: path) {
                Divider()
                let url = URL(fileURLWithPath: path)
                Button(String(localized: "Quarantine \(Quarantine.wholeItem(for: url).lastPathComponent)…")) {
                    quarantining = QuarantineTarget(url: url, item: quarantine.item(for: url) ?? url,
                                                    reason: process.rules.map(\.title).joined(separator: ", "), finding: String(process.pid))
                }
            }
            Divider()
            Button("Quit") { model.quit(process, force: false) }
                .disabled(!model.canQuit(process))
            Button("Force Quit…") { forceQuitting = process }
                .disabled(!model.canQuit(process))
        } else if !processes.isEmpty {
            Button("Quit \(processes.count) Processes") { processes.forEach { model.quit($0, force: false) } }
                .disabled(!processes.allSatisfy(model.canQuit))
        }
    }

    private func networkText(_ process: RunningProcess) -> String {
        guard let received = process.receiving, let sent = process.sending else { return "—" }
        let format = { (rate: Double) in Int64(rate).formatted(.byteCount(style: .file, spellsOutZero: false)) }
        return "↓\(format(received))/s ↑\(format(sent))/s"
    }

    private func signerText(_ process: RunningProcess) -> String {
        if process.signer.isApple { return String(localized: "Apple") }
        if let developer = process.signer.developer { return developer }
        if let team = process.signer.teamID { return String(localized: "Team \(team)") }
        if process.signer.isAdHoc { return String(localized: "Ad hoc") }
        return model.wasJudged(process) ? String(localized: "Not signed") : "—"
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: false)
                    .glassEffectID("summary", in: glass)
                Spacer(minLength: Design.spacingS)
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    private var summary: String {
        let count = String(localized: "\(model.processes.count) processes")
        let cpu = String(localized: "CPU \(model.totalCPU.formatted(.number.precision(.fractionLength(0))))%")
        let flagged = model.flaggedCount
        return [count, flagged == 0 ? nil : String(localized: "\(flagged) worth a look"), cpu].compactMap(\.self).joined(separator: " · ")
    }

    private var subtitle: String {
        model.hasRead ? String(localized: "Updates every 3 seconds") : String(localized: "Reading…")
    }
}

/// The process's icon and name, flagged when it breaks a rule. Hovering says why.
private struct ProcessNameCell: View {
    let process: RunningProcess

    var body: some View {
        HStack(spacing: Design.spacingXS) {
            icon
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            Text(process.name)
                .lineLimit(1)
                .truncationMode(.middle)
            if !process.rules.isEmpty {
                Image(systemName: process.isSerious ? "exclamationmark.triangle.fill" : "exclamationmark.circle")
                    .foregroundStyle(process.isSerious ? .orange : .secondary)
                    .accessibilityLabel(process.rules.map(\.title).joined(separator: ", "))
            }
        }
        .help(help)
    }

    @ViewBuilder
    private var icon: some View {
        if let app = process.appPath {
            Image(nsImage: AppIcons.icon(for: app))
                .resizable()
        } else {
            Image(systemName: "terminal")
                .foregroundStyle(.secondary)
        }
    }

    private var help: String {
        var lines = [process.path ?? process.name]
        lines += process.rules.map { "\($0.title): \($0.detail)" }
        return lines.joined(separator: "\n")
    }
}

/// The app or program a What It Does sheet is about.
private struct InspectedApp: Identifiable {
    let url: URL
    var id: URL { url }
}

/// App icons by path, read once: the table draws its rows again every few seconds.
@MainActor
enum AppIcons {
    private static var icons: [String: NSImage] = [:]

    static func icon(for path: String) -> NSImage {
        if let icon = icons[path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icons[path] = icon
        return icon
    }
}
