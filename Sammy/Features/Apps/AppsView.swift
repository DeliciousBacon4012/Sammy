import AppKit
import SwiftUI

/// Every installed app as icons or a list, with an info panel for the one selected.
/// Drop an app from anywhere to look at it.
struct AppsView: View {
    @Bindable var model: AppsModel
    let permissions: PermissionsModel
    @State private var showsInspector = true
    @State private var showsRemoved = false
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
                AppInspector(model: model, permissions: permissions)
                    .inspectorColumnWidth(min: 280, ideal: 330, max: 420)
            }
            .alert("Couldn't Move Everything", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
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
                        showsRemoved.toggle()
                    } label: {
                        Label("Removed", systemImage: "arrow.uturn.backward.circle")
                    }
                    .help("What Sammy moved to the Trash, to put it back")
                    .popover(isPresented: $showsRemoved, arrowEdge: .bottom) {
                        RemovedList(model: model)
                    }
                    Button {
                        showsInspector.toggle()
                    } label: {
                        Label("Info", systemImage: "info.circle")
                    }
                    .keyboardShortcut("i", modifiers: [.command, .option])
                    .help(showsInspector ? "Hide the info panel (⌥⌘I)" : "Show the info panel (⌥⌘I)")
                }
            }
            .startOnce(unless: model.hasScanned) { await model.refresh() }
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
        let count = model.listed.count == 1 ? String(localized: "1 app") : String(localized: "\(model.listed.count) apps")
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

/// The info panel: what the app is, how much space it takes, and the files it left around the
/// Mac, ticked for Move to Trash.
private struct AppInspector: View {
    @Bindable var model: AppsModel
    let permissions: PermissionsModel

    var body: some View {
        if let app = model.selected {
            ScrollView {
                VStack(alignment: .leading, spacing: Design.spacingL) {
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
                        fact("Size") { SizeText(size: model.size(of: app)) }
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

                    if let bundleID = app.bundleID {
                        Divider()
                        AppPermissionsSection(permissions: permissions, bundleID: bundleID, appName: app.name)
                    }
                    Divider()
                    AppIntelligenceSection(app: app.url)
                    Divider()
                    LeftoversSection(model: model, app: app)
                }
                .padding(Design.spacingL)
            }
        } else {
            ContentUnavailableView("No App Selected", systemImage: "app.dashed", description: Text("Choose an app, or drop one here, to see its details and the files it left on your Mac."))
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

/// The app and its leftovers, each with a checkbox, and Move to Trash.
private struct LeftoversSection: View {
    @Bindable var model: AppsModel
    let app: AppInfo
    @State private var confirms = false
    @State private var clearing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Design.spacingM) {
            HStack {
                Text("Files")
                    .font(.headline)
                Spacer()
                if model.isFindingLeftovers || model.isRemoving {
                    ProgressView().controlSize(.small)
                }
            }
            VStack(alignment: .leading, spacing: Design.spacingXS) {
                LevelSlider(levels: Strictness.allCases, selection: $model.strictness, name: \.title) {
                    Text("How Hard to Look")
                }
                .labelsHidden()
                Text(model.strictness.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: Design.spacingS) {
                ForEach(model.leftoverGroups, id: \.kind) { group in
                    VStack(alignment: .leading, spacing: Design.spacingXS) {
                        HStack {
                            Text(group.kind.title)
                            Spacer()
                            if group.size > 0 {
                                Text(group.size.formatted(.byteCount(style: .file)))
                                    .rollingNumber(group.size)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        ForEach(group.items) { item in
                            LeftoverRow(item: item, size: model.size(of: item), reason: model.unavailableReason(item), isChosen: chosen(item))
                        }
                    }
                }
            }
            .animation(.response, value: model.leftovers)

            if !model.hasFullDiskAccess, model.leftovers.contains(where: { $0.kind.isProtected }) {
                Button("Allow Full Disk Access…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .help("macOS guards other apps' containers. With Full Disk Access, Sammy can measure and move them.")
                    .buttonStyle(.glass)
            }

            if !model.clearable.isEmpty {
                Button {
                    clearing = true
                } label: {
                    Text(model.clearableSize > 0 ? "Clear Logs and Caches (\(model.clearableSize.formatted(.byteCount(style: .file))))…" : "Clear Logs and Caches…")
                        .rollingNumber(model.clearableSize)
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .disabled(model.isRemoving || model.isFindingLeftovers)
                .help("Move \(app.name)'s logs, caches, crash reports, and saved windows to the Trash. The app keeps working and makes new ones.")
                .buttonStyle(.glass)
                .confirmationDialog("Clear \(app.name)'s Logs and Caches?", isPresented: $clearing) {
                    Button("Move to Trash") { Task { await model.clearLogsAndCaches() } }
                } message: {
                    Text("\(app.name) keeps working and makes new ones as needed. Put them back from Removed in the toolbar until the Trash is emptied.")
                }
            }

            Button(role: .destructive) {
                confirms = true
            } label: {
                Text(model.chosen.isEmpty ? "Move to Trash…" : "Move \(model.chosenSize.formatted(.byteCount(style: .file))) to Trash…")
                    .rollingNumber(model.chosenSize)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(model.chosen.isEmpty || model.isRemoving || model.isFindingLeftovers)
            .confirmationDialog(title, isPresented: $confirms) {
                Button("Move to Trash", role: .destructive) {
                    Task { await model.remove() }
                }
            } message: {
                Text(message)
            }
        }
    }

    private func chosen(_ item: Leftover) -> Binding<Bool> {
        Binding(
            get: { model.chosen.contains(item.url) },
            set: { ticked in
                if ticked { model.chosen.insert(item.url) } else { model.chosen.remove(item.url) }
            }
        )
    }

    private var title: String {
        let others = model.chosen.count - (model.choosesApp ? 1 : 0)
        if model.choosesApp {
            return others == 0
                ? String(localized: "Move \(app.name) to the Trash?")
                : String(localized: "Move \(app.name) and \(others) of its files to the Trash?")
        }
        return String(localized: "Move \(others) of \(app.name)'s files to the Trash?")
    }

    private var message: String {
        var parts = [String(localized: "\(model.chosenSize.formatted(.byteCount(style: .file))) in all. Put it back from Removed in the toolbar until the Trash is emptied.")]
        if model.leftovers.contains(where: { $0.needsAdmin && model.chosen.contains($0.url) }) {
            parts.append(String(localized: "Items in system folders need an administrator password."))
        }
        if model.choosesApp, model.selectedIsRunning {
            parts.append(String(localized: "\(app.name) is open; Sammy quits it first."))
        }
        if model.leftovers.contains(where: { $0.kind == .launchDaemons || $0.kind == .launchAgents || $0.kind == .helpers }) {
            parts.append(String(localized: "Background helpers already running stop at the next restart."))
        }
        return parts.joined(separator: " ")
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
