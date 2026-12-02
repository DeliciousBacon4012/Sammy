import AppKit
import QuickLook
import SwiftUI

/// Large & Old Files: the biggest files in the home folder or on the whole disk, by kind, with
/// the old ones marked. Space shows the selected file in Quick Look.
struct LargeFilesView: View {
    @Bindable var model: LargeFilesModel
    @AppStorage(AppPreference.largeFileSize) private var smallest = Int(LargeFiles.defaultSmallest)
    @AppStorage(AppPreference.oldFileAge) private var age = LargeFiles.defaultAge
    @State private var selection: URL?
    @State private var previewing: URL?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.hasFound, !model.isFinding, !model.files.isEmpty {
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
                    Toggle(isOn: $model.showsOnlyOld) {
                        Label("Old Files Only", systemImage: "clock")
                    }
                    .help("Show only files not opened for \(ageText)")
                }
            }
            .cleanUpToolbar(apps: model.apps, isFinding: model.isFinding, help: "Look again (⌘R)") { model.find() }
            .task {
                if !model.hasFound, !model.isFinding { model.find() }
            }
            .onChange(of: model.scope) { model.find() }
            .onChange(of: smallest) { model.find() }
    }

    @ViewBuilder
    private var content: some View {
        if model.isFinding || !model.hasFound {
            WalkProgressView(
                title: model.scope == .home ? "Looking through your home folder…" : "Looking through the whole disk…",
                tally: model.tally,
                stop: model.stop
            )
        } else if model.sections.isEmpty {
            ContentUnavailableView {
                Label(model.showsOnlyOld ? "No Old Files" : "No Large Files", systemImage: "checkmark.circle")
                    .bounceOnAppear()
            } description: {
                Text(model.showsOnlyOld
                    ? "No file \(sizeText) or bigger has gone unopened for \(ageText)."
                    : "No file is \(sizeText) or bigger.")
            } actions: {
                if model.showsOnlyOld {
                    Button("Show All Files") { model.showsOnlyOld = false }
                } else {
                    Button("Look Again") { model.find() }
                }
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
            let cutoff = model.oldCutoff
            ForEach(model.sections, id: \.kind) { section in
                Section {
                    ForEach(section.files) { file in
                        LargeFileRow(file: file, isOld: file.isOld(before: cutoff), isChosen: chosen(file))
                            .tag(file.url)
                    }
                } header: {
                    CleanUpHeader(
                        title: section.kind.title,
                        size: section.files.reduce(0) { $0 + $1.size },
                        isChosen: section.files.map(chosen)
                    )
                }
            }
            if model.tally.unreadable > 0 {
                Label(model.tally.unreadable == 1
                    ? String(localized: "1 folder couldn't be read.")
                    : String(localized: "\(model.tally.unreadable.formatted()) folders couldn't be read, like macOS's own and other users'."),
                    systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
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

    private func chosen(_ file: LargeFile) -> Binding<Bool> {
        Binding(
            get: { model.chosen.contains(file.url) },
            set: { ticked in
                if ticked { model.chosen.insert(file.url) } else { model.chosen.remove(file.url) }
            }
        )
    }

    private var sizeText: String { Int64(smallest).formatted(.byteCount(style: .file)) }

    private var ageText: String {
        age % 365 == 0
            ? (age == 365 ? String(localized: "a year") : String(localized: "\(age / 365) years"))
            : String(localized: "\(age / 30) months")
    }

    private var summary: String {
        if model.chosen.isEmpty { return String(localized: "Nothing ticked") }
        let size = model.chosenSize.formatted(.byteCount(style: .file))
        return model.chosen.count == 1
            ? String(localized: "1 file · \(size)")
            : String(localized: "\(model.chosen.count) files · \(size)")
    }

    private var subtitle: String {
        guard model.hasFound, !model.isFinding else { return String(localized: "Looking…") }
        let count = model.files.count == 1 ? String(localized: "1 file") : String(localized: "\(model.files.count) files")
        let text = "\(count) · \(model.totalSize.formatted(.byteCount(style: .file)))"
        return model.wasStopped ? String(localized: "\(text) · Stopped early") : text
    }

    private var title: String {
        model.chosen.count == 1
            ? String(localized: "Move 1 file to the Trash?")
            : String(localized: "Move \(model.chosen.count) files to the Trash?")
    }

    private var message: String {
        String(localized: "\(model.chosenSize.formatted(.byteCount(style: .file))) in all. Put them back from Removed in the toolbar until the Trash is emptied.")
    }
}

/// One big file: a box to tick it, where it is, when it was last used, and its size.
private struct LargeFileRow: View {
    let file: LargeFile
    let isOld: Bool
    @Binding var isChosen: Bool

    var body: some View {
        HStack(spacing: Design.spacingS) {
            Toggle(isOn: $isChosen) { Text(file.url.lastPathComponent) }
                .toggleStyle(.checkbox)
                .labelsHidden()
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                .resizable()
                .frame(width: 24, height: 24)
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
            if isOld {
                Badge("Old")
            }
            Text(file.size.formatted(.byteCount(style: .file)))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .help(file.shown.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
    }

    private var caption: String {
        let folder = file.shown.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        if let opened = file.lastOpened, opened >= (file.modified ?? .distantPast) {
            return String(localized: "\(folder) · Opened \(opened.formatted(date: .abbreviated, time: .omitted))")
        }
        if let changed = file.modified {
            return String(localized: "\(folder) · Changed \(changed.formatted(date: .abbreviated, time: .omitted))")
        }
        return folder
    }
}

/// A walk going on: what it's doing, how many files and how much it has seen, and Stop (⌘.)
/// unless the page has its own.
struct WalkProgressView: View {
    let title: LocalizedStringKey
    let tally: WalkProgress.Tally
    var stop: (() -> Void)?

    var body: some View {
        VStack(spacing: Design.spacingM) {
            ProgressView()
            Text(title)
                .font(.headline)
            Text("\(tally.files.formatted()) files · \(tally.bytes.formatted(.byteCount(style: .file)))")
                .rollingNumber(tally.files)
                .foregroundStyle(.secondary)
            if let stop {
                Button("Stop", action: stop)
                    .keyboardShortcut(".", modifiers: .command)
                    .buttonStyle(.glass)
            }
        }
        .padding()
    }
}
