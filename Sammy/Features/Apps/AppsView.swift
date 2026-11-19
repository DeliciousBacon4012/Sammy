import AppKit
import SwiftUI

/// Every installed app as icons or a list, with an info panel for the one selected.
/// Drop an app from anywhere to look at it.
struct AppsView: View {
    @Bindable var model: AppsModel
    @State private var showsInspector = true
    @State private var isDropTargeted = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .dropDestination(for: URL.self) { urls, _ in
                model.open(urls)
            } isTargeted: { targeted in
                withAnimation(.response) { isDropTargeted = targeted }
            }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: Design.radiusM)
                        .strokeBorder(.tint, lineWidth: 3)
                        .padding(Design.spacingS)
                        .allowsHitTesting(false)
                }
            }
            .inspector(isPresented: $showsInspector) {
                AppInspector(app: model.selected, size: model.selected.flatMap(model.size(of:)))
                    .inspectorColumnWidth(min: 240, ideal: 280, max: 380)
            }
            .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search Apps")
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Picker("View", selection: $model.layout) {
                        ForEach(AppsModel.Layout.allCases) { layout in
                            Label(layout.title, systemImage: layout.symbol)
                                .accessibilityLabel(Text(layout.title))
                                .tag(layout)
                        }
                    }
                    .pickerStyle(.segmented)
                    .help("Show apps as icons or as a list")
                    Menu {
                        Picker("Sort By", selection: $model.sort) {
                            ForEach(AppsModel.Sort.allCases) { sort in
                                Text(sort.title).tag(sort)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label("Sort By", systemImage: "arrow.up.arrow.down")
                    }
                    .menuIndicator(.hidden)
                    .accessibilityValue(Text(model.sort.title))
                    .help("Sort apps by name or size")
                    Button {
                        Task { await model.refresh(remeasure: true) }
                    } label: {
                        Label("Look Again", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r")
                    .disabled(model.isScanning)
                    .help("Find apps and measure them again (⌘R)")
                    Button {
                        showsInspector.toggle()
                    } label: {
                        Label("Info", systemImage: "info.circle")
                    }
                    .keyboardShortcut("i", modifiers: [.command, .option])
                    .help(showsInspector ? "Hide the info panel (⌥⌘I)" : "Show the info panel (⌥⌘I)")
                }
            }
            .task {
                if !model.hasScanned { await model.refresh() }
            }
    }

    @ViewBuilder
    private var content: some View {
        let apps = model.shown
        if !model.hasScanned {
            ProgressView("Finding Apps…")
        } else if apps.isEmpty {
            if model.searchText.isEmpty {
                ContentUnavailableView("No Apps", systemImage: "app.dashed", description: Text("Apps in Applications show here. Drop an app to look at it."))
            } else {
                ContentUnavailableView.search(text: model.searchText)
            }
        } else {
            switch model.layout {
            case .grid: AppGrid(model: model, apps: apps)
            case .list: AppList(model: model, apps: apps)
            }
        }
    }

    private var subtitle: String {
        let count = String(localized: "\(model.apps.count) apps")
        guard let total = model.totalSize else {
            return model.hasScanned ? String(localized: "\(count) · Measuring…") : count
        }
        return "\(count) · \(total.formatted(.byteCount(style: .file)))"
    }
}

private struct AppGrid: View {
    let model: AppsModel
    let apps: [AppInfo]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 116, maximum: 150), spacing: Design.spacingS)], spacing: Design.spacingS) {
                    ForEach(apps) { app in
                        AppTile(app: app, size: model.size(of: app), isSelected: model.selection == app.id) {
                            withAnimation(.response) { model.selection = app.id }
                        }
                        .id(app.id)
                    }
                }
                .padding(Design.spacingL)
            }
            // A click between the icons clears the selection, as in Finder.
            .background {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { model.selection = nil }
            }
            // An app dropped or picked elsewhere scrolls into view.
            .onChange(of: model.selection, initial: true) { _, selection in
                if let selection { withAnimation(.panel) { proxy.scrollTo(selection) } }
            }
        }
    }
}

private struct AppTile: View {
    let app: AppInfo
    let size: Int64?
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(spacing: Design.spacingXS) {
                AppIcon(url: app.url)
                    .frame(width: 64, height: 64)
                    .padding(.bottom, Design.spacingXS)
                Text(app.name)
                    .font(.callout)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                SizeText(size: size)
                    .font(.caption)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
            }
            .padding(Design.spacingS)
            .frame(maxWidth: .infinity)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: Design.radiusS).fill(.tint)
                }
            }
            .contentShape(.rect(cornerRadius: Design.radiusS))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel(app.name)
        .accessibilityValue(Text(size?.formatted(.byteCount(style: .file)) ?? String(localized: "Measuring")))
        .contextMenu { AppMenu(app: app) }
    }
}

private struct AppList: View {
    @Bindable var model: AppsModel
    let apps: [AppInfo]

    var body: some View {
        ScrollViewReader { proxy in
            list
                .onChange(of: model.selection, initial: true) { _, selection in
                    if let selection { withAnimation(.panel) { proxy.scrollTo(selection) } }
                }
        }
    }

    private var list: some View {
        List(apps, selection: $model.selection) { app in
            HStack(spacing: Design.spacingM) {
                AppIcon(url: app.url)
                    .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name)
                    if let bundleID = app.bundleID {
                        Text(bundleID)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let version = app.version {
                    Text(version)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                SizeText(size: model.size(of: app))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 70, alignment: .trailing)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
            .contextMenu { AppMenu(app: app) }
        }
        .listStyle(.inset)
    }
}

/// The info panel: what the app is, where it is, and how much space it takes.
private struct AppInspector: View {
    let app: AppInfo?
    let size: Int64?

    var body: some View {
        if let app {
            ScrollView {
                VStack(spacing: Design.spacingL) {
                    VStack(spacing: Design.spacingS) {
                        AppIcon(url: app.url)
                            .frame(width: 96, height: 96)
                        Text(app.name)
                            .font(.title2.weight(.semibold))
                            .multilineTextAlignment(.center)
                        if let version = app.version {
                            Text("Version \(version)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)

                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Design.spacingM, verticalSpacing: Design.spacingS) {
                        fact("Size") { SizeText(size: size) }
                        if let bundleID = app.bundleID {
                            fact("Bundle ID") { Text(bundleID).textSelection(.enabled) }
                        }
                        fact("Location") {
                            Text(app.url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .textSelection(.enabled)
                        }
                        if app.isApple {
                            fact("Made By") { Text("Apple") }
                        }
                    }
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([app.url])
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(Design.spacingL)
            }
        } else {
            ContentUnavailableView("No App Selected", systemImage: "app.dashed", description: Text("Choose an app, or drop one here, to see its details."))
        }
    }

    private func fact(_ title: LocalizedStringKey, @ViewBuilder value: () -> some View) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            value()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AppMenu: View {
    let app: AppInfo

    var body: some View {
        Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([app.url])
        }
        if let bundleID = app.bundleID {
            Button("Copy Bundle ID") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(bundleID, forType: .string)
            }
        }
    }
}

/// An app's size, or a quiet placeholder while it's measured.
private struct SizeText: View {
    let size: Int64?

    var body: some View {
        if let size {
            Text(size.formatted(.byteCount(style: .file)))
                .monospacedDigit()
        } else {
            Text("Measuring…")
        }
    }
}

/// Finder's icon for the app. Icons are drawn lazily, so asking for one doesn't hold up the list.
private struct AppIcon: View {
    let url: URL

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .accessibilityHidden(true)
    }
}
