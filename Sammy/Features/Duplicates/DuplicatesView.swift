import AppKit
import QuickLook
import SwiftUI

/// Duplicates: one section per file with copies, the kept copy unticked. Space shows the
/// selected copy in Quick Look.
struct DuplicatesView: View {
    @Bindable var model: DuplicatesModel
    @State private var selection: URL?
    @State private var previewing: URL?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.isFinding, model.hasFound {
                    ScanningAgainBar(text: again, stop: model.stop)
                } else if !model.groups.isEmpty {
                    CleanUpBar(
                        summary: summary,
                        isBusy: model.apps.isRemoving,
                        canMove: !model.chosen.isEmpty,
                        title: title,
                        message: message
                    ) {
                        await model.remove()
                    }
                }
            }
            .animation(.response, value: model.isFinding)
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Look In", selection: $model.scope) {
                        Text("Home Folder").tag(LargeFiles.Scope.home)
                        Text("Whole Disk").tag(LargeFiles.Scope.wholeDisk)
                    }
                    .pickerStyle(.segmented)
                }
                ToolbarItem(placement: .primaryAction) {
                    Picker(selection: $model.keepRule) {
                        ForEach(DuplicatesModel.KeepRule.allCases, id: \.self) { rule in
                            Text(rule.title).tag(rule)
                        }
                    } label: {
                        Label("Which to Keep", systemImage: "checkmark.seal")
                    }
                    .pickerStyle(.menu)
                    .help("Which copy stays in each group. The others are ticked.")
                    .disabled(model.groups.isEmpty)
                }
            }
            .cleanUpToolbar(apps: model.apps, isFinding: model.isFinding, help: "Look again (⌘R)") { model.find() }
            .task { await model.load() }
            .onChange(of: model.scope) { model.findIfNeeded() }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasFound {
            // Blank for the moment it takes to read the last list.
            if model.isFinding {
                ScanProgressPage(
                    title: isComparing ? "Comparing Files…" : model.scope == .home ? "Looking Through Your Home Folder…" : "Looking Through the Whole Disk…",
                    systemImage: "doc.on.doc",
                    fraction: isComparing ? Double(model.compared.done) / Double(model.compared.of) : nil,
                    detail: isComparing ? comparedLine : model.tally.line,
                    stop: model.stop
                )
            } else {
                // Something has to be here, or the page's toolbar and task go with it.
                Color.clear
            }
        } else if model.groups.isEmpty {
            ScanResultPage(
                title: model.wasStopped ? "Stopped" : "No Duplicates",
                systemImage: model.wasStopped ? "stop.circle" : "checkmark.circle",
                tint: model.wasStopped ? .secondary : .green,
                caption: model.wasStopped
                    ? String(localized: "The comparison didn't finish, so nothing is listed.")
                    : String(localized: "No two files of 1 MB or more have the same bytes."),
                note: model.apps.hasFullDiskAccess ? nil : FullDiskAccess.notSearched
            ) {
                Button("Look Again") { model.find() }
                    .buttonStyle(.glass)
                    .disabled(model.isFinding)
            }
        } else {
            list
        }
    }

    private var list: some View {
        List(selection: $selection) {
            if !model.apps.hasFullDiskAccess {
                Section {
                    FullDiskAccessNote(text: "Desktop, Documents, and Downloads need Full Disk Access to be searched.")
                }
            }
            ForEach(model.groups) { group in
                let kept = model.kept(in: group)?.url
                Section {
                    ForEach(group.files) { file in
                        DuplicateRow(file: file, isKept: file.url == kept, isChosen: chosen(file))
                            .tag(file.url)
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.kept(in: group)?.url.lastPathComponent ?? group.name)
                                .font(.headline)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("\(group.files.count) copies · \(group.length.formatted(.byteCount(style: .file))) each")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(model.freed(by: group).formatted(.byteCount(style: .file)))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.inset)
        .quickLookPreview($previewing)
        .onKeyPress(.space) {
            guard let selection else { return .ignored }
            previewing = previewing == nil ? selection : nil
            return .handled
        }
        .onExitCommand { selection = nil }
        .contextMenu(forSelectionType: URL.self) { urls in
            if let url = urls.first {
                Button("Quick Look") { previewing = url }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }

    private func chosen(_ file: DuplicateFile) -> Binding<Bool> {
        Binding(
            get: { model.chosen.contains(file.url) },
            set: { ticked in
                if ticked { model.chosen.insert(file.url) } else { model.chosen.remove(file.url) }
            }
        )
    }

    private var summary: String {
        if model.chosen.isEmpty { return String(localized: "Nothing ticked") }
        let size = model.chosenSize.formatted(.byteCount(style: .file))
        return model.chosen.count == 1
            ? String(localized: "1 copy · \(size)")
            : String(localized: "\(model.chosen.count) copies · \(size)")
    }

    private var isComparing: Bool { model.compared.of > 0 }

    private var comparedLine: String {
        String(localized: "\(model.compared.done.formatted()) of \(model.compared.of.formatted()) files")
    }

    private var again: String {
        isComparing ? String(localized: "Comparing \(comparedLine)") : String(localized: "Looking again · \(model.tally.line)")
    }

    private var subtitle: String {
        guard let found = model.found else { return String(localized: "Looking…") }
        let count = model.groups.count == 1 ? String(localized: "1 file with copies") : String(localized: "\(model.groups.count) files with copies")
        return "\(count) · \(model.totalFreed.formatted(.byteCount(style: .file))) · \(found.date.whenScanned)"
    }

    private var title: String {
        model.chosen.count == 1
            ? String(localized: "Move 1 copy to the Trash?")
            : String(localized: "Move \(model.chosen.count) copies to the Trash?")
    }

    private var message: String {
        String(localized: "Frees about \(model.chosenSize.formatted(.byteCount(style: .file))). One copy of each file always stays. Put them back from Removed in the toolbar until the Trash is emptied.")
    }
}

/// One copy: a box to tick it, where it is, when it changed, and what moving it frees.
private struct DuplicateRow: View {
    let file: DuplicateFile
    let isKept: Bool
    @Binding var isChosen: Bool

    var body: some View {
        HStack(spacing: Design.spacingS) {
            Toggle(isOn: $isChosen) { Text(file.shown.path) }
                .toggleStyle(.checkbox)
                .labelsHidden()
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                .resizable()
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.url.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: Design.spacingXS)
            if isKept {
                Badge("Kept", color: .green)
            }
            if file.freed == 0 {
                Badge("Clone")
                    .help("Shares its space with another copy, so moving it frees almost nothing.")
            }
            Text(file.freed.formatted(.byteCount(style: .file)))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .help(file.shown.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
    }

    private var caption: String {
        let folder = file.shown.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        guard let modified = file.modified else { return folder }
        return String(localized: "\(folder) · Changed \(modified.formatted(date: .abbreviated, time: .shortened))")
    }
}
