import AppKit
import SwiftUI

/// The main window: categories in the sidebar, and the long list of settings beside them.
struct SettingsWindow: View {
    @State private var model = SettingsModel()

    var body: some View {
        NavigationSplitView {
            Sidebar(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            SettingsList(model: model)
        }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search Settings")
        .navigationTitle("Sammy")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await model.refresh() }
                } label: {
                    Label("Read Again", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r")
                .disabled(model.isReading)
                .help("Read every setting again (⌘R)")
                FilterMenu(model: model)
            }
        }
        .task { await model.refresh() }
        // Settings may have changed in System Settings or Terminal while Sammy was in the background.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refresh() }
        }
    }

    private var subtitle: String {
        let total = Catalog.all.count
        let shown = model.shownCount
        return shown == total
            ? String(localized: "\(total) settings")
            : String(localized: "\(shown) of \(total) settings")
    }
}

private struct Sidebar: View {
    @Bindable var model: SettingsModel

    var body: some View {
        List(selection: $model.selection) {
            Label("All Settings", systemImage: "switch.2")
                .badge(model.totalCount)
                .tag(SettingsModel.SidebarItem.all)
            Section("Categories") {
                ForEach(Category.allCases, id: \.self) { category in
                    Label(category.title, systemImage: category.symbol)
                        .badge(model.count(in: category))
                        .tag(SettingsModel.SidebarItem.category(category))
                }
            }
        }
    }
}

private struct SettingsList: View {
    let model: SettingsModel

    var body: some View {
        let categories = model.shownCategories
        if categories.isEmpty {
            emptyState
        } else {
            List {
                ForEach(categories, id: \.category) { entry in
                    Section {
                        ForEach(entry.settings) { setting in
                            SettingRow(setting: setting, reading: model.reading(of: setting), isChanged: model.isChanged(setting))
                        }
                    } header: {
                        Label(entry.category.title, systemImage: entry.category.symbol)
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !model.searchText.isEmpty {
            ContentUnavailableView.search(text: model.searchText)
        } else {
            ContentUnavailableView {
                Label("No Matching Settings", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("Choose more in the Filter menu.")
            } actions: {
                Button("Show Everything") { model.showEverything() }
            }
        }
    }
}

/// One menu for what the list shows: by state, by rating, and by tag. Tick several tags to see
/// settings with any of them.
private struct FilterMenu: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Menu {
            Section("Show") {
                Picker("Show", selection: $model.show) {
                    ForEach(SettingsModel.Show.allCases) { show in
                        Text(show.title).tag(show)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Section("Ratings") {
                ForEach(Rating.allCases, id: \.self) { rating in
                    Toggle(isOn: binding(rating, in: \.selectedRatings)) {
                        Text("\(rating.title) (\(model.count(of: rating).formatted()))")
                    }
                }
            }
            Section("Tags") {
                ForEach(Tag.allCases, id: \.self) { tag in
                    Toggle(isOn: binding(tag, in: \.selectedTags)) {
                        Label("\(tag.title) (\(model.count(of: tag).formatted()))", systemImage: tag.symbol)
                    }
                    .help(tag.detail)
                }
            }
            if model.isFiltered {
                Divider()
                Button("Show Everything") { model.showEverything() }
            }
        } label: {
            Label("Filter", systemImage: model.isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .menuIndicator(.hidden)
        .accessibilityValue(Text(model.isFiltered ? "Filtered" : "Showing everything"))
        .help("Choose which settings to show")
    }

    private func binding<Item: Hashable>(_ item: Item, in set: ReferenceWritableKeyPath<SettingsModel, Set<Item>>) -> Binding<Bool> {
        Binding(
            get: { model[keyPath: set].contains(item) },
            set: { selected in
                if selected { model[keyPath: set].insert(item) } else { model[keyPath: set].remove(item) }
            }
        )
    }
}
