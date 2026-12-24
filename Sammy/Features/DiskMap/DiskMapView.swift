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
    /// The slice or row the pointer is on.
    @State private var hovered: URL?
    @State private var trashing: DiskItem?
    /// The item Quick Look shows, from Space on the selected row.
    @State private var previewing: URL?
    @Namespace private var glass

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.map != nil { bar }
            }
            .animation(.response, value: model.path)
            .animation(.response, value: model.isMeasuringShown)
            .task { await model.load() }
            .navigationSubtitle(model.map.map { String(localized: "\($0.root.size.formatted(.byteCount(style: .file))) · Measured \($0.date.whenScanned.lowercased())") } ?? "")
            .inspector(isPresented: $model.showsSystemData) {
                SystemDataInspector(model: model)
                    .inspectorColumnWidth(min: 280, ideal: 320, max: 420)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Toggle(isOn: $model.showsSystemData) {
                        Label("System Data", systemImage: "info.circle")
                    }
                    .help("What's in System Data, and the space macOS frees by itself")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        place(VolumeWalker.startupData)
                        place(.homeDirectory)
                        ForEach(otherPlaces, id: \.self) { place($0) }
                        Divider()
                        Button("Choose Folder…", systemImage: "folder.badge.plus") { choosing = true }
                            .keyboardShortcut("o")
                    } label: {
                        Label(model.path.first.map(model.title(of:)) ?? String(localized: "Choose What to Map"), systemImage: symbol(for: model.path.first))
                            .labelStyle(.titleAndIcon)
                    }
                    .help("What to map: the whole disk, your home folder, or a folder you choose (⌘O)")
                }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { model.show(url) }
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
        if let current = model.current {
            HStack(spacing: 0) {
                ring(current)
                    .frame(minWidth: 200, idealWidth: 320, maxWidth: 380)
                    .padding(Design.spacingL)
                list(current)
            }
        } else if model.isMeasuringShown {
            ScanProgressPage(
                title: "Measuring \(model.path.first.map(model.title(of:)) ?? "")…",
                systemImage: "chart.pie",
                fraction: model.fraction,
                detail: model.tally.line,
                stop: model.stop
            )
        } else {
            ContentUnavailableView {
                Label("Map Your Disk", systemImage: "chart.pie")
            } description: {
                Text("See what takes space on your Mac, biggest first, and click into folders to find what you don't need. Nothing is changed until you move something to the Trash.")
            } actions: {
                VStack(spacing: Design.spacingS) {
                    Button("Map \(DiskMapModel.diskName)") { model.mapWholeDisk() }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                    HStack {
                        Button("Map Home Folder") { model.show(.homeDirectory) }
                        Button("Choose Folder…") { choosing = true }
                    }
                }
            }
        }
    }

    /// A place in the Map menu, with a checkmark when it's the one shown.
    private func place(_ url: URL) -> some View {
        Toggle(isOn: Binding(get: { model.path.first == url }, set: { _ in
            selection = nil
            model.show(url)
        })) {
            Label(url == .homeDirectory ? String(localized: "Home Folder") : model.title(of: url), systemImage: symbol(for: url))
        }
    }

    private func symbol(for place: URL?) -> String {
        switch place {
        case nil, VolumeWalker.startupData: "internaldrive"
        case URL.homeDirectory: "house"
        default: "folder"
        }
    }

    private var otherPlaces: [URL] {
        model.maps.map(\.root.url).filter { $0 != VolumeWalker.startupData && $0 != .homeDirectory }
    }

    private func ring(_ folder: DiskItem) -> some View {
        let slices = DiskSlice.slices(of: folder)
        let pointed = slices.first { $0.item?.url == (hovered ?? selection) && $0.item != nil }
        return Chart(slices) { slice in
            SectorMark(angle: .value("Size", slice.size), innerRadius: .ratio(DiskSlice.hole), angularInset: 1)
                .cornerRadius(4)
                .foregroundStyle(slice.color)
                .opacity(pointed == nil || pointed?.id == slice.id ? 1 : 0.35)
        }
        .chartLegend(.hidden)
        .chartOverlay { _ in
            GeometryReader { proxy in
                Color.clear
                    .contentShape(.rect)
                    .onContinuousHover { phase in
                        if case .active(let point) = phase {
                            hovered = DiskSlice.slice(at: point, in: proxy.size, of: slices)?.item?.url
                        } else {
                            hovered = nil
                        }
                    }
                    .onTapGesture { point in
                        guard let item = DiskSlice.slice(at: point, in: proxy.size, of: slices)?.item else { return }
                        hovered = nil
                        if item.isFolder { open(item) } else { selection = item.url }
                    }
            }
        }
        .overlay {
            // The middle names what the pointer is on, or else the folder.
            VStack(spacing: 2) {
                Text(pointed?.item?.name ?? model.title(of: folder.url))
                    .font(.headline)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                Text((pointed?.size ?? folder.size).formatted(.byteCount(style: .file)))
                    .font(.title2.weight(.semibold))
                    .rollingNumber(pointed?.size ?? folder.size)
                if let pointed, folder.size > 0 {
                    Text((Double(pointed.size) / Double(folder.size)).formatted(.percent.precision(.fractionLength(0))))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 140)
            .allowsHitTesting(false)
        }
        .animation(.response, value: pointed?.id)
        .accessibilityLabel(String(localized: "Ring of what takes space in \(model.title(of: folder.url))"))
    }

    private func open(_ item: DiskItem) {
        selection = nil
        hovered = nil
        model.open(item)
    }

    private func list(_ folder: DiskItem) -> some View {
        let colors = DiskSlice.colors(for: folder)
        return List(selection: $selection) {
            if model.leftOutGuarded, model.path.count == 1 {
                Section {
                    FullDiskAccessNote(text: "Desktop, Documents, Downloads, and other apps' data need Full Disk Access to be measured.")
                        .selectionDisabled()
                }
            }
            Section {
                ForEach(folder.children) { item in
                    DiskItemRow(item: item, total: folder.size, color: colors[item.url])
                        .tag(item.url)
                        .onHover { inside in
                            if inside { hovered = item.url } else if hovered == item.url { hovered = nil }
                        }
                }
                if folder.smallerCount > 0 {
                    LabeledContent(folder.smallerCount == 1 ? String(localized: "1 smaller item") : String(localized: "\(folder.smallerCount.formatted()) smaller items")) {
                        Text(folder.smallerSize.formatted(.byteCount(style: .file)))
                            .rollingNumber(folder.smallerSize)
                    }
                    .foregroundStyle(.secondary)
                }
                if model.path.count == 1, let map = model.map, map.notMeasured * 100 > map.root.size {
                    LabeledContent("Not measured") {
                        Text(map.notMeasured.formatted(.byteCount(style: .file)))
                    }
                    .foregroundStyle(.secondary)
                    .help("The disk holds this much more: files macOS doesn't let Sammy see")
                    .selectionDisabled()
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
        // The ring has no edge under the toolbar, so the list beside it gets a soft one.
        .scrollEdgeEffectStyle(.soft, for: .top)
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
                if item.isFolder { Button("Open") { open(item) } }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                Divider()
                Button("Move to Trash…") { trashing = item }
            }
        } primaryAction: { urls in
            if let url = urls.first, let item = folder.children.first(where: { $0.url == url }), item.isFolder { open(item) }
        }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                breadcrumb
                Spacer(minLength: Design.spacingS)
                if model.isMeasuringShown {
                    GlassSummary(text: model.fraction.map { String(localized: "Measuring again · \($0.formatted(.percent.precision(.fractionLength(0))))") }
                        ?? String(localized: "Measuring again · \(model.tally.line)"), isBusy: true)
                        .glassEffectID("summary", in: glass)
                    Button("Stop") { model.stop() }
                        .buttonStyle(.glass)
                        .keyboardShortcut(".", modifiers: .command)
                        .help("Stop, and keep this map (⌘.)")
                        .glassEffectID("action", in: glass)
                } else if let first = model.path.first {
                    Button("Measure Again") { model.scan(first) }
                        .buttonStyle(.glass)
                        .keyboardShortcut("r")
                        .help("Measure \(model.title(of: first)) again (⌘R)")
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

/// One slice of the ring: a big item with a color of its own, or the rest in gray.
struct DiskSlice: Identifiable {
    let id: String
    let size: Int64
    let item: DiskItem?
    let color: Color

    /// The hole's share of the ring's radius.
    static let hole = 0.62

    /// The biggest items each get one, in this order. Its row in the list has the same color.
    private static let palette: [Color] = [.blue, .purple, .pink, .orange, .yellow, .green, .teal, .indigo]

    /// The items with a color: the biggest, as long as they're wide enough to see.
    private static func colored(in folder: DiskItem) -> [(item: DiskItem, color: Color)] {
        zip(folder.children, palette).filter { $0.0.size * 200 >= folder.size && $0.0.size > 0 }.map { ($0.0, $0.1) }
    }

    static func colors(for folder: DiskItem) -> [URL: Color] {
        Dictionary(colored(in: folder).map { ($0.item.url, $0.color) }) { first, _ in first }
    }

    static func slices(of folder: DiskItem) -> [DiskSlice] {
        let big = colored(in: folder)
        var slices = big.map { DiskSlice(id: $0.item.url.path, size: $0.item.size, item: $0.item, color: $0.color) }
        let rest = folder.size - big.reduce(0) { $0 + $1.item.size }
        if rest > 0 { slices.append(DiskSlice(id: "rest", size: rest, item: nil, color: .gray.opacity(0.35))) }
        return slices
    }

    /// The slice under `point`, or nil in the hole and outside the ring. Slices go clockwise from
    /// the top.
    static func slice(at point: CGPoint, in size: CGSize, of slices: [DiskSlice]) -> DiskSlice? {
        let radius = min(size.width, size.height) / 2
        let x = point.x - size.width / 2, y = point.y - size.height / 2
        let distance = hypot(x, y)
        guard distance <= radius, distance >= radius * hole else { return nil }
        var turn = atan2(x, -y) / (2 * .pi)
        if turn < 0 { turn += 1 }
        let target = turn * Double(slices.reduce(0) { $0 + $1.size })
        var passed = 0.0
        return slices.first { slice in
            passed += Double(slice.size)
            return target < passed
        }
    }
}

/// One item: icon, name, a bar of its share in its slice's color, its size, and when it last changed.
private struct DiskItemRow: View {
    let item: DiskItem
    let total: Int64
    /// Its slice's color, or nil when it's in the gray one.
    let color: Color?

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
                // Up to 200 points for the whole folder, narrower when the window is.
                GeometryReader { proxy in
                    Capsule()
                        .fill(color ?? .gray.opacity(0.5))
                        .frame(width: max(2, proxy.size.width * share))
                }
                .frame(maxWidth: 200)
                .frame(height: 5)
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
