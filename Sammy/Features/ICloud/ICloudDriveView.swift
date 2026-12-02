import AppKit
import SwiftUI

/// Clean Up › iCloud Drive: what iCloud Drive and each app's folder hold, how much of it is on
/// this Mac, and the biggest and oldest files, to remove downloads or move them to the Trash.
struct ICloudDriveView: View {
    @Bindable var model: ICloudDriveModel
    @State private var list = FileList.biggest
    @State private var trashing: ICloudFile?
    @State private var confirmsFreeUp = false
    @Namespace private var glass

    enum FileList: String, CaseIterable {
        case biggest, oldest, duplicates, freeUp

        var title: LocalizedStringKey {
            switch self {
            case .biggest: "Biggest"
            case .oldest: "Oldest"
            case .duplicates: "Duplicates"
            case .freeUp: "Free Up Space"
            }
        }
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.drive != nil || model.isReading { bar }
            }
            .animation(.response, value: model.isReading)
            .navigationSubtitle(model.drive.map { String(localized: "\($0.size.formatted(.byteCount(style: .file))) in iCloud") } ?? "")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Files", selection: $list) {
                        ForEach(FileList.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(model.drive == nil)
                }
            }
            .task { if model.drive == nil { model.read() } }
            .onChange(of: list) { _, list in
                if list == .duplicates, model.duplicates == nil { model.findDuplicates() }
            }
            .confirmationDialog(
                trashing.map { String(localized: "Move \($0.name) to the Trash?") } ?? "",
                isPresented: Binding(get: { trashing != nil }, set: { if !$0 { trashing = nil } }),
                presenting: trashing
            ) { file in
                Button("Move to Trash") { model.moveToTrash(file) }
            } message: { _ in
                Text("It's removed from iCloud on all your devices. iCloud keeps it in Recently Deleted for 30 days, where you can get it back.")
            }
            .alert("Couldn't Change the File", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
    }

    @ViewBuilder
    private var content: some View {
        if let drive = model.drive, !drive.containers.isEmpty {
            List {
                Section {
                    ForEach(drive.containers) { container in
                        ContainerRow(container: container, name: model.name(of: container), onMac: model.onMac(container))
                    }
                } header: {
                    Text("Folders")
                } footer: {
                    Text("Apps keep their own folders in iCloud, often hidden from Finder.")
                        .foregroundStyle(.secondary)
                }
                if list == .duplicates {
                    duplicates(in: drive)
                } else if list == .freeUp {
                    freeUp(in: drive)
                } else {
                    Section(list == .biggest ? "Biggest Files" : "Oldest Files") {
                        ForEach(list == .biggest ? drive.biggest() : drive.oldest()) { file in
                            ICloudFileRow(file: file, status: model.status(of: file), place: place(of: file, in: drive))
                                .contextMenu { menu(for: file) }
                        }
                    }
                }
            }
            .listStyle(.inset)
        } else if model.isReading {
            ProgressView("Reading iCloud Drive…")
        } else {
            ContentUnavailableView {
                Label("Nothing in iCloud Drive", systemImage: "icloud")
            } description: {
                Text(model.drive?.unreadable ?? 0 > 0
                    ? "Sammy couldn't read iCloud Drive's folder on this Mac."
                    : "iCloud Drive is off, or nothing has been saved to it from this Mac.")
            } actions: {
                Button("Read Again") { model.read() }
            }
        }
    }

    /// Files on this Mac not opened lately, ticked, biggest first, to remove their downloads.
    @ViewBuilder
    private func freeUp(in drive: ICloudDrive) -> some View {
        Section {
            Picker("Not opened for", selection: $model.freeUpAge) {
                ForEach(ICloudDriveModel.freeUpAges, id: \.self) { days in
                    Text(Self.ageTitle(days)).tag(days)
                }
            }
            .pickerStyle(.menu)
            let candidates = model.freeUpCandidates
            if candidates.isEmpty {
                Text("Every file on this Mac was opened lately, or isn't downloaded.")
                    .foregroundStyle(.secondary)
            }
            ForEach(candidates) { file in
                HStack(spacing: Design.spacingS) {
                    Toggle(isOn: Binding(
                        get: { model.freeUpChosen.contains(file.url) },
                        set: { if $0 { model.freeUpChosen.insert(file.url) } else { model.freeUpChosen.remove(file.url) } }
                    )) { Text(file.name) }
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    ICloudFileRow(file: file, status: model.status(of: file), place: place(of: file, in: drive))
                }
                .contextMenu { menu(for: file) }
            }
        } header: {
            Text("Not Opened Lately")
        } footer: {
            Text("Removing a download frees its space on this Mac. The file stays in iCloud on all your devices and downloads again when you open it.")
                .foregroundStyle(.secondary)
        }
    }

    static func ageTitle(_ days: Int) -> String {
        switch days {
        case 30: String(localized: "1 Month")
        case 90: String(localized: "3 Months")
        case 180: String(localized: "6 Months")
        default: String(localized: "1 Year")
        }
    }

    /// Each set of identical files, with what removing the extra copies would win back.
    @ViewBuilder
    private func duplicates(in drive: ICloudDrive) -> some View {
        if let groups = model.duplicates {
            if groups.isEmpty {
                Section("Duplicates") {
                    Text("No two files on this Mac are the same.")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(groups, id: \.first!.id) { group in
                Section {
                    ForEach(group) { file in
                        ICloudFileRow(file: file, status: model.status(of: file), place: place(of: file, in: drive))
                            .contextMenu { menu(for: file) }
                    }
                } header: {
                    Text(String(localized: "\(group.count) copies of \(group[0].name) · \((group[0].size * Int64(group.count - 1)).formatted(.byteCount(style: .file))) extra"))
                }
            }
            Section {
            } footer: {
                Text("Only files on this Mac are compared, since reading the others would download them. Files match when their contents are exactly the same.")
                    .foregroundStyle(.secondary)
            }
        } else {
            Section("Duplicates") {
                HStack(spacing: Design.spacingS) {
                    ProgressView().controlSize(.small)
                    Text("Comparing files…")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func menu(for file: ICloudFile) -> some View {
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
        Divider()
        if model.status(of: file) == .downloaded {
            Button("Remove Download") { model.removeDownload(file) }
        } else {
            Button("Download") { model.download(file) }
        }
        Divider()
        Button("Move to Trash…") { trashing = file }
    }

    /// The app's folder or iCloud Drive, then the folders inside it.
    private func place(of file: ICloudFile, in drive: ICloudDrive) -> String {
        guard let container = drive.containers.first(where: { $0.id == file.container }) else { return "" }
        let inside = file.url.deletingLastPathComponent().path.replacingOccurrences(of: container.url.path, with: "")
        return model.name(of: container) + inside.replacingOccurrences(of: "/", with: " › ")
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: model.isReading)
                    .glassEffectID("summary", in: glass)
                Spacer(minLength: Design.spacingS)
                if list == .freeUp {
                    Button("Remove Downloads…") { confirmsFreeUp = true }
                        .buttonStyle(.glassProminent)
                        .disabled(model.isReading || model.isFreeingUp || model.freeUpChosen.isEmpty)
                        .glassEffectID("action", in: glass)
                        .confirmationDialog(model.freeUpChosen.count == 1 ? String(localized: "Remove 1 download?") : String(localized: "Remove \(model.freeUpChosen.count) downloads?"), isPresented: $confirmsFreeUp) {
                            Button("Remove Downloads") { Task { await model.freeUpSpace() } }
                            Button("Cancel", role: .cancel) {}
                                .keyboardShortcut(.cancelAction)
                        } message: {
                            Text("Frees \(model.freeUpChosenSize.formatted(.byteCount(style: .file))) on this Mac. The files stay in iCloud on all your devices and download again when you open them.")
                        }
                } else {
                    Button("Read Again") { model.read() }
                        .buttonStyle(.glass)
                        .disabled(model.isReading)
                        .glassEffectID("action", in: glass)
                }
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    private var summary: String {
        guard let drive = model.drive, !model.isReading else { return String(localized: "Reading iCloud Drive…") }
        if list == .freeUp {
            let ticked = model.freeUpChosen.isEmpty ? String(localized: "Nothing ticked") : String(localized: "\(model.freeUpChosenSize.formatted(.byteCount(style: .file))) ticked")
            return model.freed > 0 ? String(localized: "\(model.freed.formatted(.byteCount(style: .file))) freed · \(ticked)") : ticked
        }
        return String(localized: "\(drive.size.formatted(.byteCount(style: .file))) in iCloud · \(model.onMac.formatted(.byteCount(style: .file))) on this Mac")
    }
}

/// iCloud Drive or one app's folder: its icon, name, files, and sizes.
private struct ContainerRow: View {
    let container: ICloudContainer
    let name: String
    let onMac: Int64

    var body: some View {
        HStack(spacing: Design.spacingS) {
            icon
                .resizable()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .lineLimit(1)
                Text(container.fileCount == 1 ? String(localized: "1 file") : String(localized: "\(container.fileCount.formatted()) files"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Design.spacingS)
            VStack(alignment: .trailing, spacing: 2) {
                Text(container.size.formatted(.byteCount(style: .file)))
                    .rollingNumber(container.size)
                Text(String(localized: "\(onMac.formatted(.byteCount(style: .file))) on this Mac"))
                    .rollingNumber(onMac)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([container.url]) }
        }
    }

    private var icon: Image {
        if let bundleID = container.bundleID, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
        }
        return Image(nsImage: NSWorkspace.shared.icon(forFile: container.url.path))
    }
}

/// One file: name, where it is, size, date, and whether it's on this Mac.
private struct ICloudFileRow: View {
    let file: ICloudFile
    let status: ICloudStatus
    let place: String

    var body: some View {
        HStack(spacing: Design.spacingS) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                .resizable()
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(place)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Design.spacingS)
            Badge(status == .downloaded ? "On This Mac" : "Only in iCloud")
            VStack(alignment: .trailing, spacing: 2) {
                Text(file.size.formatted(.byteCount(style: .file)))
                    .monospacedDigit()
                if let modified = file.modified {
                    Text(modified, format: .dateTime.year().month().day())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 80, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
