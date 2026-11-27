import AppKit
import Charts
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
    @Namespace private var glass

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if !model.path.isEmpty { bar }
            }
            .animation(.response, value: model.path)
            .animation(.response, value: model.isScanning)
            .navigationSubtitle(model.current.map { "\($0.name) · \($0.size.formatted(.byteCount(style: .file)))" } ?? "")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        choosing = true
                    } label: {
                        Label("Choose Folder…", systemImage: "folder")
                    }
                    .keyboardShortcut("o")
                    .help("Choose a folder to map (⌘O)")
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
                    .frame(minWidth: 260, idealWidth: 320, maxWidth: 380)
                    .padding(Design.spacingL)
                list(current)
            }
        } else if model.isScanning {
            ProgressView {
                Text("Measuring \(model.path.first?.lastPathComponent ?? "")…")
            }
        } else {
            ContentUnavailableView {
                Label("Map Your Disk", systemImage: "chart.pie")
            } description: {
                Text("See what takes space in a folder, biggest first, and click into folders to find what you don't need. Sizes are what's used on disk. Nothing is changed until you move something to the Trash.")
            } actions: {
                Button("Map Home Folder") { model.scan(URL.homeDirectory) }
                Button("Choose Folder…") { choosing = true }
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
                Text(folder.name)
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(folder.size.formatted(.byteCount(style: .file)))
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 140)
            .allowsHitTesting(false)
        }
        .accessibilityLabel(String(localized: "Ring of what takes space in \(folder.name)"))
    }

    private func list(_ folder: DiskItem) -> some View {
        List(selection: $selection) {
            Section {
                ForEach(folder.children) { item in
                    DiskItemRow(item: item, total: folder.size)
                        .tag(item.url)
                }
                if folder.smallerCount > 0 {
                    LabeledContent(folder.smallerCount == 1 ? String(localized: "1 smaller file") : String(localized: "\(folder.smallerCount.formatted()) smaller files")) {
                        Text(folder.smallerSize.formatted(.byteCount(style: .file)))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.secondary)
                }
            } footer: {
                if folder.unreadable > 0 {
                    Text(folder.unreadable == 1
                        ? String(localized: "1 folder couldn't be read, so the size may be short. Full Disk Access lets Sammy see everything.")
                        : String(localized: "\(folder.unreadable.formatted()) folders couldn't be read, so the size may be short. Full Disk Access lets Sammy see everything."))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .listStyle(.inset)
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
                        .glassEffectID("action", in: glass)
                } else if let first = model.path.first {
                    Button("Measure Again") { model.scan(first) }
                        .buttonStyle(.glass)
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
                Button(url.lastPathComponent) {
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
                Capsule()
                    .fill(.tint.opacity(0.6))
                    .frame(width: max(2, 160 * share), height: 4)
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
