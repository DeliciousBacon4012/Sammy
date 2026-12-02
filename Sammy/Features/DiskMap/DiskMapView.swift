import AppKit
import Charts
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// Clean Up › Disk Map: a ring of what takes space in a folder, biggest first, to click into
/// folders and move what isn't needed to the Trash.
struct DiskMapView: View {
    @Bindable var model: DiskMapModel
    @State private var choosing = false
    @State private var selection: URL?
    @State private var angle: Int64?
    @State private var trashing: DiskItem?
    /// The item Quick Look shows, from Space on the selected row.
    @State private var previewing: URL?
    @Namespace private var glass

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if !model.path.isEmpty { bar }
            }
            .animation(.response, value: model.path)
            .animation(.response, value: model.isScanning)
            .navigationSubtitle(model.current.map { "\(model.title(of: $0.url)) · \($0.size.formatted(.byteCount(style: .file)))" } ?? "")
            .inspector(isPresented: $model.showsSystemData) {
                SystemDataInspector(model: model)
                    .inspectorColumnWidth(min: 280, ideal: 320, max: 420)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Toggle(isOn: $model.showsSystemData) {
                        Label("System Data", systemImage: "internaldrive")
                    }
                    .help("What's in System Data, and the space macOS frees by itself")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(DiskMapModel.diskName) { model.mapWholeDisk() }
                        Button("Home Folder") { model.scan(URL.homeDirectory) }
                        Divider()
                        Button("Choose Folder…") { choosing = true }
                            .keyboardShortcut("o")
                    } label: {
                        Label("Map", systemImage: "folder")
                    }
                    .help("Map the whole disk, your home folder, or a folder you choose (⌘O)")
                }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { model.scan(url) }
            }
            .confirmationDialog(
                trashing.map { String(localized: "Move \($0.name) to the Trash?") } ?? "",
                isPresented: Binding(get: { trashing != nil }, set: { if !$0 { trashing = nil } }),
                presenting: trashing
            ) { item in
                Button("Move to Trash") { model.moveToTrash(item) }
            } message: { item in
                Text("It frees \(item.size.formatted(.byteCount(style: .file))) once the Trash is emptied. You can put it back until then.")
            }
            .alert("Couldn't Move It", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
    }

    @ViewBuilder
    private var content: some View {
        if let current = model.current, !model.isScanning {
            HStack(spacing: 0) {
                ring(current)
                    .frame(minWidth: 200, idealWidth: 320, maxWidth: 380)
                    .padding(Design.spacingL)
                list(current)
            }
        } else if model.isScanning {
            WalkProgressView(
                title: "Measuring \(model.path.first.map(model.title(of:)) ?? "")…",
                tally: model.tally
            )
        } else {
            ContentUnavailableView {
                Label("Map Your Disk", systemImage: "chart.pie")
            } description: {
                Text("See what takes space on your Mac, biggest first, and click into folders to find what you don't need. Sizes are what's used on disk. Nothing is changed until you move something to the Trash.")
            } actions: {
                VStack(spacing: Design.spacingS) {
                    Button("Map \(DiskMapModel.diskName)") { model.mapWholeDisk() }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                    HStack {
                        Button("Map Home Folder") { model.scan(URL.homeDirectory) }
                        Button("Choose Folder…") { choosing = true }
                    }
                }
            }
        }
    }

    /// The biggest items as slices, with the rest as one.
    private struct Slice: Identifiable {
        let id: String
        let name: String
        let size: Int64
        let item: DiskItem?
    }

    private func slices(_ folder: DiskItem) -> [Slice] {
        let shown = folder.children.prefix(12).filter { $0.size > 0 }
        var slices = shown.map { Slice(id: $0.url.path, name: $0.name, size: $0.size, item: $0) }
        let rest = folder.size - shown.reduce(0) { $0 + $1.size }
        if rest > 0 { slices.append(Slice(id: "rest", name: String(localized: "Everything else"), size: rest, item: nil)) }
        return slices
    }

    private func ring(_ folder: DiskItem) -> some View {
        let slices = slices(folder)
        return Chart(slices) { slice in
            SectorMark(angle: .value("Size", slice.size), innerRadius: .ratio(0.58), angularInset: 1)
                .cornerRadius(4)
                .foregroundStyle(by: .value("Item", slice.name))
                .opacity(slice.item == nil ? 0.35 : (selection == nil || selection == slice.item?.url ? 1 : 0.5))
        }
        .chartLegend(.hidden)
        .chartAngleSelection(value: $angle)
        .onChange(of: angle) { _, value in
            guard let value else { return }
            // Find the slice the click landed in, and open it when it's a folder.
            var total: Int64 = 0
            for slice in slices {
                total += slice.size
                if value <= total {
                    if let item = slice.item {
                        selection = item.url
                        if item.isFolder { model.open(item) }
                    }
                    break
                }
            }
            angle = nil
        }
        .overlay {
            VStack(spacing: 2) {
                Text(model.title(of: folder.url))
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(folder.size.formatted(.byteCount(style: .file)))
                    .font(.title3)
                    .rollingNumber(folder.size)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 140)
            .allowsHitTesting(false)
        }
        .accessibilityLabel(String(localized: "Ring of what takes space in \(model.title(of: folder.url))"))
    }

    private func list(_ folder: DiskItem) -> some View {
        List(selection: $selection) {
            if model.leftOutGuarded, model.path.count == 1 {
                Section {
                    FullDiskAccessNote(text: "Desktop, Documents, Downloads, and other apps' data need Full Disk Access to be measured.")
                        .selectionDisabled()
                }
            }
            Section {
                ForEach(folder.children) { item in
                    DiskItemRow(item: item, total: folder.size)
                        .tag(item.url)
                }
                if folder.smallerCount > 0 {
                    LabeledContent(folder.smallerCount == 1 ? String(localized: "1 smaller file") : String(localized: "\(folder.smallerCount.formatted()) smaller files")) {
                        Text(folder.smallerSize.formatted(.byteCount(style: .file)))
                            .rollingNumber(folder.smallerSize)
                    }
                    .foregroundStyle(.secondary)
                }
                if folder.unreadable > 0 {
                    // A row, not a footer: list footers stay on one line.
                    Label(folder.unreadable == 1
                        ? String(localized: "1 folder couldn't be read, so the size may be short. Full Disk Access lets Sammy see everything.")
                        : String(localized: "\(folder.unreadable.formatted()) folders couldn't be read, so the size may be short. Full Disk Access lets Sammy see everything."),
                        systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .selectionDisabled()
                }
            }
        }
        .listStyle(.inset)
        // Space shows the selected item in Quick Look, Delete asks to move it to the Trash, and
        // Esc clears the selection, as in Finder.
        .quickLookPreview($previewing)
        .onKeyPress(.space) {
            guard let selection else { return .ignored }
            previewing = previewing == nil ? selection : nil
            return .handled
        }
        .onDeleteCommand {
            if let selection, let item = folder.children.first(where: { $0.url == selection }) { trashing = item }
        }
        .onExitCommand { selection = nil }
        .contextMenu(forSelectionType: URL.self) { urls in
            if let url = urls.first, let item = folder.children.first(where: { $0.url == url }) {
                if item.isFolder { Button("Open") { model.open(item) } }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                Divider()
                Button("Move to Trash…") { trashing = item }
            }
        } primaryAction: { urls in
            if let url = urls.first, let item = folder.children.first(where: { $0.url == url }), item.isFolder { model.open(item) }
        }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                if model.isScanning {
                    GlassSummary(text: String(localized: "Measuring…"), isBusy: true)
                        .glassEffectID("summary", in: glass)
                } else {
                    breadcrumb
                        .glassEffectID("summary", in: glass)
                }
                Spacer(minLength: Design.spacingS)
                if model.isScanning {
                    Button("Stop") { model.stop() }
                        .buttonStyle(.glass)
                        .keyboardShortcut(".", modifiers: .command)
                        .help("Stop measuring (⌘.)")
                        .glassEffectID("action", in: glass)
                } else if let first = model.path.first {
                    Button("Measure Again") { model.scan(first) }
                        .buttonStyle(.glass)
                        .keyboardShortcut("r")
                        .help("Measure this folder again (⌘R)")
                        .glassEffectID("action", in: glass)
                }
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    /// Each folder opened so far; clicking one goes back to it.
    private var breadcrumb: some View {
        HStack(spacing: 2) {
            ForEach(Array(model.path.enumerated()), id: \.offset) { index, url in
                if index > 0 {
                    Image(systemName: "chevron.compact.right")
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                Button(model.title(of: url)) {
                    selection = nil
                    model.go(to: url)
                }
                .buttonStyle(.borderless)
                .lineLimit(1)
                .disabled(index == model.path.count - 1)
            }
        }
        .padding(.horizontal, Design.spacingM)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .capsule)
    }
}

/// One item: icon, name, a bar of its share, its size, and when it last changed.
private struct DiskItemRow: View {
    let item: DiskItem
    let total: Int64

    var body: some View {
        HStack(spacing: Design.spacingS) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                // Up to 160 points for the whole folder, narrower when the window is.
                GeometryReader { proxy in
                    Capsule()
                        .fill(.tint.opacity(0.6))
                        .frame(width: max(2, proxy.size.width * share))
                }
                .frame(maxWidth: 160)
                .frame(height: 4)
                .accessibilityHidden(true)
            }
            Spacer(minLength: Design.spacingS)
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.size.formatted(.byteCount(style: .file)))
                    .monospacedDigit()
                if let modified = item.modified {
                    Text(modified, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize()
            if item.isFolder {
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var share: CGFloat {
        total > 0 ? CGFloat(Double(item.size) / Double(total)) : 0
    }
}

/// The inspector beside the map: the disk's space, the folders behind System Data, and local
/// Time Machine snapshots. Read each time it opens; nothing here changes anything.
private struct SystemDataInspector: View {
    let model: DiskMapModel

    var body: some View {
        Group {
            if let data = model.systemData {
                Form {
                    Section("This Disk") {
                        SpaceBar(data: data)
                        SpaceRow(title: "Used", size: data.used - data.purgeable, color: SpaceBar.used)
                        SpaceRow(title: "macOS Can Free", size: data.purgeable, color: SpaceBar.purgeable)
                        SpaceRow(title: "Free", size: data.available, color: SpaceBar.free)
                    }
                    Section {
                        ForEach(data.parts) { part in
                            LabeledContent {
                                Text(part.size.formatted(.byteCount(style: .file)))
                                    .monospacedDigit()
                            } label: {
                                Text(part.kind.title)
                                Text(part.kind.detail)
                            }
                            .contextMenu {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([part.url]) }
                            }
                        }
                    } header: {
                        Text("What's in System Data")
                    } footer: {
                        Text(data.parts.contains { $0.unreadable > 0 }
                            ? "Some folders couldn't be read, so these may be short. Full Disk Access lets Sammy see everything."
                            : "macOS manages these. Map a folder to see what's inside it.")
                            .foregroundStyle(.secondary)
                    }
                    Section {
                        if data.snapshots.isEmpty {
                            Text("None on this Mac")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(data.snapshots, id: \.self) { date in
                                Text(date.formatted(date: .abbreviated, time: .shortened))
                            }
                        }
                    } header: {
                        Text("Time Machine Snapshots")
                    } footer: {
                        Text("Time Machine keeps these on the disk until it can back up. macOS removes them by itself when space is needed, which is part of what it can free.")
                            .foregroundStyle(.secondary)
                    }
                }
                .formStyle(.grouped)
            } else {
                ProgressView("Reading System Data…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { model.readSystemData() }
    }
}

/// One part of the space bar, with its color as the legend.
private struct SpaceRow: View {
    let title: LocalizedStringKey
    let size: Int64
    let color: AnyShapeStyle

    var body: some View {
        LabeledContent {
            Text(size.formatted(.byteCount(style: .file)))
                .rollingNumber(size)
        } label: {
            HStack(spacing: Design.spacingXS) {
                Circle().fill(color).frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(title)
            }
        }
    }
}

/// Used, what macOS can free, and free space as one bar.
private struct SpaceBar: View {
    static let used = AnyShapeStyle(.tint)
    static let purgeable = AnyShapeStyle(Color.mint)
    static let free = AnyShapeStyle(.quaternary)

    let data: SystemData

    var body: some View {
        Chart(parts, id: \.name) { part in
            BarMark(x: .value("Size", part.size), stacking: .normalized)
                .foregroundStyle(part.style)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartPlotStyle { $0.clipShape(.capsule) }
        .frame(height: 10)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "\(data.used.formatted(.byteCount(style: .file))) used of \(data.capacity.formatted(.byteCount(style: .file)))"))
    }

    private var parts: [(name: String, size: Int64, style: AnyShapeStyle)] {
        [
            ("used", max(data.used - data.purgeable, 0), Self.used),
            ("purgeable", max(data.purgeable, 0), Self.purgeable),
            ("free", max(data.available, 0), Self.free),
        ]
    }
}
