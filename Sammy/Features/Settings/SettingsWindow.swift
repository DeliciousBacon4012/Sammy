import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The main window: the sidebar picks settings or a tool, and the detail shows it.
struct SettingsWindow: View {
    @Bindable var model: SettingsModel
    let apps: AppsModel
    let orphans: OrphansModel
    let developer: DeveloperFilesModel
    let plugins: PluginsModel
    let packages: PackagesModel
    let network: NetworkIdentityModel
    let wifi: WiFiNetworksModel
    let media: MediaAlertsModel
    let listening: ListeningAppsModel
    let lockDown: LockDownModel
    let traces: TracesModel
    let startup: StartupItemsModel
    let permissions: PermissionsModel
    let compress: CompressModel
    let scrub: ScrubModel
    let blur: ScrubModel
    let suspicious: SuspiciousModel
    let malware: MalwareScanModel
    let virusTotal: VirusTotalModel
    let verify: VerifyModel
    let explain: ExplainModel
    let ask: AskSammy
    let diskMap: DiskMapModel
    let icloud: ICloudDriveModel
    let backups: DeviceBackupsModel
    let photos: PhotosCleanupModel
    let updates: UpdatesModel
    let transcribe: TranscribeModel
    let translate: TranslateModel
    let searchable: SearchableModel
    let cutOut: CutOutModel
    let tools: CleanUpTools
    let work: RunningWork
    @AppStorage(AppPreference.readsWhenActive) private var readsWhenActive = true
    @AppStorage(AppPreference.dockBadge) private var showsDockBadge = true

    var body: some View {
        NavigationSplitView {
            Sidebar(model: model, apps: apps, orphans: orphans, developer: developer, plugins: plugins, packages: packages, compress: compress, scrub: scrub, blur: blur, transcribe: transcribe, translate: translate, searchable: searchable, cutOut: cutOut, verify: verify, tools: tools, work: work)
                .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 300)
        } detail: {
            switch model.selection {
            case .apps: AppsView(model: apps, permissions: permissions)
            case .orphans: OrphansView(model: orphans)
            case .developer: DeveloperFilesView(model: developer)
            case .plugins: PluginsView(model: plugins)
            case .packages: PackagesView(model: packages)
            case .diskMap: DiskMapView(model: diskMap)
            case .icloud: ICloudDriveView(model: icloud)
            case .backups: DeviceBackupsView(model: backups)
            case .photos: PhotosCleanupView(model: photos)
            case .updates: UpdatesView(model: updates)
            case .transcribe: TranscribeView(model: transcribe)
            case .translate: TranslateView(model: translate)
            case .searchable: SearchableView(model: searchable)
            case .cutOut: CutOutView(model: cutOut)
            case .network: NetworkIdentityView(model: network)
            case .wifiNetworks: WiFiNetworksView(model: wifi)
            case .media: MediaAlertsView(model: media)
            case .listening: ListeningAppsView(model: listening)
            case .lockDown: LockDownView(model: lockDown)
            case .traces: TracesView(model: traces)
            case .startup: StartupItemsView(model: startup)
            case .permissions: PermissionsView(model: permissions)
            case .compress: CompressView(model: compress)
            case .scrub: ScrubView(model: scrub)
            case .blur: ScrubView(model: blur)
            case .suspicious: SuspiciousView(model: suspicious, virusTotal: virusTotal, explain: explain, quarantine: tools.quarantine)
            case .processes: ProcessesView(model: tools.processes, quarantine: tools.quarantine)
            case .malwareScan: MalwareScanView(model: malware, virusTotal: virusTotal, explain: explain, quarantine: tools.quarantine, watch: tools.watch)
            case .verify: VerifyView(model: verify, virusTotal: virusTotal)
            case .systemJunk: SystemJunkView(model: tools.junk)
            case .largeFiles: LargeFilesView(model: tools.large)
            case .duplicates: DuplicatesView(model: tools.duplicates)
            case .maintenance: MaintenanceView(model: tools.maintenance)
            case .setUp: SetUpView(model: model, hasFullDiskAccess: apps.hasFullDiskAccess)
            case .smartCare: SmartCareView(model: tools.smartCare) { model.selection = $0 }
            case .all, .group, .category: SettingsDetail(model: model, ask: ask)
            }
        }
        .alert("Couldn't Change the Setting", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .sheet(item: $model.review) { _ in BatchReviewSheet(model: model) }
        // Set Up This Mac's buttons, and the same two in the File menu.
        .fileExporter(isPresented: $model.isSavingProfile, document: model.isSavingProfile ? ProfileDocument(profile: model.currentProfile()) : nil, contentType: .json, defaultFilename: String(localized: "Sammy Setup")) { result in
            if case .success = result { UserDefaults.standard.set(Date.now.timeIntervalSinceReferenceDate, forKey: AppPreference.lastSavedSetup) }
            if case .failure(let error) = result {
                model.profileNotice = SettingsModel.ProfileNotice(title: String(localized: "Couldn't Save the Setup"), message: error.localizedDescription)
            }
        }
        .fileImporter(isPresented: $model.isOpeningProfile, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result { Task { await model.openProfile(url) } }
        }
        .fileDialogDefaultDirectory(SetUpView.suggestedFolder)
        .alert(model.profileNotice?.title ?? "", isPresented: Binding(get: { model.profileNotice != nil }, set: { if !$0 { model.profileNotice = nil } })) {
            Button("OK") { model.profileNotice = nil }
        } message: {
            Text(model.profileNotice?.message ?? "")
        }
        .navigationTitle(model.selection.pageTitle)
        .task { await model.refresh() }
        // The Dock icon counts what isn't applied yet, so it isn't forgotten.
        .onChange(of: model.unappliedCount, initial: true) { updateDockBadge() }
        .onChange(of: showsDockBadge) { updateDockBadge() }
        // Settings may have changed in System Settings or Terminal while Sammy was in the
        // background, and apps may have been installed or removed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard readsWhenActive else { return }
            Task { await model.refresh() }
            if apps.hasScanned { Task { await apps.refresh() } }
        }
    }
}

extension SettingsWindow {
    private func updateDockBadge() {
        let count = model.unappliedCount
        NSApp.dockTile.badgeLabel = showsDockBadge && count > 0 ? count.formatted() : nil
    }
}

/// The settings list, with its search, filters, and the bars for changes that wait.
private struct SettingsDetail: View {
    @Bindable var model: SettingsModel
    let ask: AskSammy
    @State private var showsHistory = false

    var body: some View {
        VStack(spacing: 0) {
            Banners(model: model)
            SettingsList(model: model, ask: ask)
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if !model.pendingAdmin.isEmpty {
                    PendingBar(model: model)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if !model.restartQueue.isEmpty {
                    RestartBar(model: model)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if model.hasRead {
                    StatusBar(model: model)
                }
            }
        }
        .animation(.panel, value: model.appsToReopen)
        .animation(.panel, value: model.pendingAdmin)
        .animation(.panel, value: model.changedSince)
        .animation(.panel, value: model.restartQueue)
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search or Ask")
        // Return asks when no setting has the words.
        .onSubmit(of: .search) { if model.shownCount == 0 { ask.ask(model.searchText, in: model) } }
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.reviewRecommended()
                } label: {
                    Label("Use Recommended…", systemImage: "checkmark.circle")
                }
                .disabled(!model.hasRead || model.isReading || model.isApplyingAdmin || model.recommendedChanges.isEmpty)
                .help(model.hasRead && model.recommendedChanges.isEmpty
                    ? String(localized: "Your Mac already follows every Recommended setting Sammy can change here")
                    : String(localized: "Review every Recommended setting your Mac doesn't follow yet, and use them in one step"))
                Button {
                    Task { await model.refresh() }
                } label: {
                    Label("Read Again", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r")
                .disabled(model.isReading)
                .help("Read every setting again (⌘R)")
                Button {
                    showsHistory.toggle()
                } label: {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                .help("Changes Sammy made, to undo them")
                .popover(isPresented: $showsHistory, arrowEdge: .bottom) {
                    HistoryList(model: model)
                }
                FilterMenu(model: model)
            }
        }
    }

    private var subtitle: String {
        let total = model.listedCount
        let shown = model.shownCount
        let count = shown == total
            ? (total == 1 ? String(localized: "1 setting") : String(localized: "\(total) settings"))
            : String(localized: "\(shown) of \(total) settings")
        return model.isDryRun ? String(localized: "Dry Run · \(count)") : count
    }
}

/// Settings first, grouped like System Settings' panes, then a section per kind of tool.
/// Which sections and groups are open is kept between launches.
private struct Sidebar: View {
    @Bindable var model: SettingsModel
    let apps: AppsModel
    let orphans: OrphansModel
    let developer: DeveloperFilesModel
    let plugins: PluginsModel
    let packages: PackagesModel
    let compress: CompressModel
    let scrub: ScrubModel
    let blur: ScrubModel
    let transcribe: TranscribeModel
    let translate: TranslateModel
    let searchable: SearchableModel
    let cutOut: CutOutModel
    let verify: VerifyModel
    let tools: CleanUpTools
    let work: RunningWork
    @AppStorage("sidebar.settingsOpen") private var settingsOpen = true
    @AppStorage("sidebar.cleanUpOpen") private var cleanUpOpen = true
    @AppStorage("sidebar.privacyOpen") private var privacyOpen = true
    @AppStorage("sidebar.filesOpen") private var filesOpen = true
    @AppStorage("sidebar.securityOpen") private var securityOpen = true
    /// The groups showing their categories, by raw value. They start closed, so the tools fit below.
    @AppStorage("sidebar.openGroups") private var openGroups = ""

    var body: some View {
        List(selection: $model.selection) {
            Label(SettingsModel.SidebarItem.smartCare.pageTitle, systemImage: "sparkle.magnifyingglass")
                .rowStatus(count: 0, isBusy: work.isBusy(.smartCare))
                .tag(SettingsModel.SidebarItem.smartCare)
            Label(SettingsModel.SidebarItem.setUp.pageTitle, systemImage: "laptopcomputer.and.arrow.down")
                .tag(SettingsModel.SidebarItem.setUp)
            Section("Settings", isExpanded: $settingsOpen) {
                Label(SettingsModel.SidebarItem.all.pageTitle, systemImage: "switch.2")
                    .badge(model.totalCount)
                    .tag(SettingsModel.SidebarItem.all)
                ForEach(CategoryGroup.allCases) { group in
                    DisclosureGroup(isExpanded: isOpen(group)) {
                        ForEach(group.categories, id: \.self) { category in
                            Label(category.title, systemImage: category.symbol)
                                .badge(model.count(in: category))
                                .tag(SettingsModel.SidebarItem.category(category))
                        }
                    } label: {
                        Label(group.title, systemImage: group.symbol)
                            .badge(model.count(in: group))
                            .tag(SettingsModel.SidebarItem.group(group))
                    }
                }
            }
            Section("Clean Up", isExpanded: $cleanUpOpen) {
                Label(SettingsModel.SidebarItem.systemJunk.pageTitle, systemImage: "bubbles.and.sparkles")
                    .rowStatus(count: tools.junk.hasFound ? tools.junk.items.count : 0, isBusy: work.isBusy(.systemJunk))
                    .tag(SettingsModel.SidebarItem.systemJunk)
                Label(SettingsModel.SidebarItem.largeFiles.pageTitle, systemImage: "doc.badge.clock")
                    .rowStatus(count: tools.large.hasFound ? tools.large.files.count : 0, isBusy: work.isBusy(.largeFiles))
                    .tag(SettingsModel.SidebarItem.largeFiles)
                Label(SettingsModel.SidebarItem.duplicates.pageTitle, systemImage: "doc.on.doc")
                    .rowStatus(count: tools.duplicates.hasFound ? tools.duplicates.groups.count : 0, isBusy: work.isBusy(.duplicates))
                    .tag(SettingsModel.SidebarItem.duplicates)
                Label(SettingsModel.SidebarItem.maintenance.pageTitle, systemImage: "wrench.and.screwdriver")
                    .rowStatus(count: 0, isBusy: work.isBusy(.maintenance))
                    .tag(SettingsModel.SidebarItem.maintenance)
                Label(SettingsModel.SidebarItem.apps.pageTitle, systemImage: "shippingbox")
                    .rowStatus(count: apps.hasScanned ? apps.listed.count : 0, isBusy: work.isBusy(.apps))
                    .tag(SettingsModel.SidebarItem.apps)
                    // Dropping an app here opens it in Applications.
                    .dropDestination(for: URL.self) { urls, _ in
                        guard apps.open(urls) else { return false }
                        model.selection = .apps
                        return true
                    }
                Label(SettingsModel.SidebarItem.updates.pageTitle, systemImage: "arrow.down.app")
                    .rowStatus(count: 0, isBusy: work.isBusy(.updates))
                    .tag(SettingsModel.SidebarItem.updates)
                Label(SettingsModel.SidebarItem.orphans.pageTitle, systemImage: "questionmark.folder")
                    .rowStatus(count: orphans.hasFound ? orphans.groups.count : 0, isBusy: work.isBusy(.orphans))
                    .tag(SettingsModel.SidebarItem.orphans)
                Label(SettingsModel.SidebarItem.developer.pageTitle, systemImage: "hammer")
                    .rowStatus(count: developer.hasFound ? developer.items.count : 0, isBusy: work.isBusy(.developer))
                    .tag(SettingsModel.SidebarItem.developer)
                Label(SettingsModel.SidebarItem.plugins.pageTitle, systemImage: "puzzlepiece.extension")
                    .rowStatus(count: plugins.hasFound ? plugins.items.count : 0, isBusy: work.isBusy(.plugins))
                    .tag(SettingsModel.SidebarItem.plugins)
                Label(SettingsModel.SidebarItem.diskMap.pageTitle, systemImage: "chart.pie")
                    .rowStatus(count: 0, isBusy: work.isBusy(.diskMap))
                    .tag(SettingsModel.SidebarItem.diskMap)
                Label(SettingsModel.SidebarItem.icloud.pageTitle, systemImage: "icloud")
                    .rowStatus(count: 0, isBusy: work.isBusy(.icloud))
                    .tag(SettingsModel.SidebarItem.icloud)
                Label(SettingsModel.SidebarItem.backups.pageTitle, systemImage: "iphone")
                    .rowStatus(count: 0, isBusy: work.isBusy(.backups))
                    .tag(SettingsModel.SidebarItem.backups)
                Label(SettingsModel.SidebarItem.photos.pageTitle, systemImage: "photo.on.rectangle.angled")
                    .rowStatus(count: 0, isBusy: work.isBusy(.photos))
                    .tag(SettingsModel.SidebarItem.photos)
                Label(SettingsModel.SidebarItem.packages.pageTitle, systemImage: "archivebox")
                    .rowStatus(count: packages.hasFound ? packages.packages.count : 0, isBusy: work.isBusy(.packages))
                    .tag(SettingsModel.SidebarItem.packages)
            }
            Section("Privacy", isExpanded: $privacyOpen) {
                Label(SettingsModel.SidebarItem.network.pageTitle, systemImage: "network.badge.shield.half.filled")
                    .rowStatus(count: 0, isBusy: work.isBusy(.network))
                    .tag(SettingsModel.SidebarItem.network)
                Label(SettingsModel.SidebarItem.wifiNetworks.pageTitle, systemImage: "wifi")
                    .rowStatus(count: 0, isBusy: work.isBusy(.wifiNetworks))
                    .tag(SettingsModel.SidebarItem.wifiNetworks)
                Label(SettingsModel.SidebarItem.media.pageTitle, systemImage: "web.camera")
                    .rowStatus(count: 0, isBusy: work.isBusy(.media))
                    .tag(SettingsModel.SidebarItem.media)
                Label(SettingsModel.SidebarItem.listening.pageTitle, systemImage: "antenna.radiowaves.left.and.right")
                    .rowStatus(count: 0, isBusy: work.isBusy(.listening))
                    .tag(SettingsModel.SidebarItem.listening)
                Label(SettingsModel.SidebarItem.lockDown.pageTitle, systemImage: "lock.shield")
                    .rowStatus(count: 0, isBusy: work.isBusy(.lockDown))
                    .tag(SettingsModel.SidebarItem.lockDown)
                Label(SettingsModel.SidebarItem.traces.pageTitle, systemImage: "eraser")
                    .rowStatus(count: 0, isBusy: work.isBusy(.traces))
                    .tag(SettingsModel.SidebarItem.traces)
                Label(SettingsModel.SidebarItem.startup.pageTitle, systemImage: "power")
                    .rowStatus(count: 0, isBusy: work.isBusy(.startup))
                    .tag(SettingsModel.SidebarItem.startup)
                Label(SettingsModel.SidebarItem.permissions.pageTitle, systemImage: "hand.raised")
                    .rowStatus(count: 0, isBusy: work.isBusy(.permissions))
                    .tag(SettingsModel.SidebarItem.permissions)
            }
            Section("Security", isExpanded: $securityOpen) {
                Label(SettingsModel.SidebarItem.suspicious.pageTitle, systemImage: "exclamationmark.shield")
                    .rowStatus(count: 0, isBusy: work.isBusy(.suspicious))
                    .tag(SettingsModel.SidebarItem.suspicious)
                Label(SettingsModel.SidebarItem.malwareScan.pageTitle, systemImage: "ladybug")
                    .rowStatus(count: 0, isBusy: work.isBusy(.malwareScan))
                    .tag(SettingsModel.SidebarItem.malwareScan)
                Label(SettingsModel.SidebarItem.processes.pageTitle, systemImage: "cpu")
                    .tag(SettingsModel.SidebarItem.processes)
            }
            Section("Files", isExpanded: $filesOpen) {
                Label(SettingsModel.SidebarItem.compress.pageTitle, systemImage: "arrow.down.right.and.arrow.up.left")
                    .rowStatus(count: compress.jobs.count, isBusy: work.isBusy(.compress))
                    .tag(SettingsModel.SidebarItem.compress)
                    // Dropping videos here adds them to Compress.
                    .dropDestination(for: URL.self) { urls, _ in
                        guard compress.add(urls) > 0 else { return false }
                        model.selection = .compress
                        return true
                    }
                Label(SettingsModel.SidebarItem.scrub.pageTitle, systemImage: "eye.slash")
                    .rowStatus(count: scrub.jobs.count, isBusy: work.isBusy(.scrub))
                    .tag(SettingsModel.SidebarItem.scrub)
                    // Dropping files here cleans them.
                    .dropDestination(for: URL.self) { urls, _ in
                        guard scrub.add(urls) > 0 else { return false }
                        model.selection = .scrub
                        return true
                    }
                Label(SettingsModel.SidebarItem.blur.pageTitle, systemImage: "person.crop.square")
                    .rowStatus(count: blur.jobs.count, isBusy: work.isBusy(.blur))
                    .tag(SettingsModel.SidebarItem.blur)
                    // Dropping pictures and videos here blurs them.
                    .dropDestination(for: URL.self) { urls, _ in
                        guard blur.add(urls) > 0 else { return false }
                        model.selection = .blur
                        return true
                    }
                Label(SettingsModel.SidebarItem.transcribe.pageTitle, systemImage: "captions.bubble")
                    .rowStatus(count: transcribe.jobs.count, isBusy: work.isBusy(.transcribe))
                    .tag(SettingsModel.SidebarItem.transcribe)
                    // Dropping recordings and videos here transcribes them.
                    .dropDestination(for: URL.self) { urls, _ in
                        guard transcribe.add(urls) > 0 else { return false }
                        model.selection = .transcribe
                        return true
                    }
                Label(SettingsModel.SidebarItem.translate.pageTitle, systemImage: "translate")
                    .rowStatus(count: translate.jobs.count, isBusy: work.isBusy(.translate))
                    .tag(SettingsModel.SidebarItem.translate)
                    // Dropping subtitles and text files here translates them.
                    .dropDestination(for: URL.self) { urls, _ in
                        guard translate.add(urls) > 0 else { return false }
                        model.selection = .translate
                        return true
                    }
                Label(SettingsModel.SidebarItem.searchable.pageTitle, systemImage: "doc.text.magnifyingglass")
                    .rowStatus(count: searchable.jobs.count, isBusy: work.isBusy(.searchable))
                    .tag(SettingsModel.SidebarItem.searchable)
                    // Dropping scanned PDFs here makes them searchable.
                    .dropDestination(for: URL.self) { urls, _ in
                        guard searchable.add(urls) > 0 else { return false }
                        model.selection = .searchable
                        return true
                    }
                Label(SettingsModel.SidebarItem.cutOut.pageTitle, systemImage: "person.and.background.dotted")
                    .rowStatus(count: cutOut.jobs.count, isBusy: work.isBusy(.cutOut))
                    .tag(SettingsModel.SidebarItem.cutOut)
                    // Dropping photos here cuts out their subjects.
                    .dropDestination(for: URL.self) { urls, _ in
                        guard cutOut.add(urls) > 0 else { return false }
                        model.selection = .cutOut
                        return true
                    }
                Label(SettingsModel.SidebarItem.verify.pageTitle, systemImage: "checkmark.seal")
                    .rowStatus(count: 0, isBusy: work.isBusy(.verify))
                    .tag(SettingsModel.SidebarItem.verify)
                    // Dropping a file here checks it.
                    .dropDestination(for: URL.self) { urls, _ in
                        guard let url = urls.first else { return false }
                        verify.open(url)
                        model.selection = .verify
                        return true
                    }
            }
        }
        // Choosing a category opens its group, so the selection is never hidden.
        .onChange(of: model.selection) { _, selection in
            if case .category(let category) = selection, !isOpen(category.group).wrappedValue {
                isOpen(category.group).wrappedValue = true
            }
        }
    }

    private func isOpen(_ group: CategoryGroup) -> Binding<Bool> {
        Binding(
            get: { openGroups.split(separator: ",").contains(Substring(group.rawValue)) },
            set: { open in
                var groups = Set(openGroups.split(separator: ",").map(String.init))
                if open { groups.insert(group.rawValue) } else { groups.remove(group.rawValue) }
                openGroups = groups.sorted().joined(separator: ",")
            }
        )
    }
}

private struct SettingsList: View {
    let model: SettingsModel
    let ask: AskSammy
    @Environment(\.undoManager) private var undoManager
    @AppStorage(AppPreference.showsRecommendations) private var showsRecommendations = true
    @AppStorage(AppPreference.showsNotes) private var showsNotes = true
    @AppStorage(AppPreference.showsTags) private var showsTags = true

    var body: some View {
        let categories = model.shownCategories
        if categories.isEmpty {
            // Fills the page, so the bars stay at the top and bottom.
            emptyState
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            list(categories)
        }
    }

    private func list(_ categories: [(category: Category, settings: [Setting])]) -> some View {
        List {
            if ask.canAsk(model.searchText) {
                AskSammyRow(ask: ask, model: model)
            }
            ForEach(categories, id: \.category) { entry in
                Section {
                    ForEach(entry.settings) { setting in
                        SettingRow(
                            setting: setting,
                            reading: model.reading(of: setting),
                            isChanged: model.isChanged(setting),
                            blocker: model.blocker(for: setting),
                            pending: model.pending(for: setting),
                            queued: model.queued(for: setting),
                            notKept: model.notKept.contains(setting.id),
                            changedSince: model.changedSince.contains { $0.id == setting.id }
                        ) { value in
                            Task { await model.change(setting, to: value, undoManager: undoManager) }
                        }
                    }
                    if entry.category == .privacy, ICloudSyncing.matches(model.searchText) {
                        ICloudSyncingGuide()
                    }
                } header: {
                    Label(entry.category.title, systemImage: entry.category.symbol)
                }
            }
        }
        .listStyle(.inset)
        // The status bar and the bars above it hold text, so rows don't show through them.
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .environment(\.rowDisplay, RowDisplay(showsRecommendations: showsRecommendations, showsNotes: showsNotes, showsTags: showsTags))
    }

    @ViewBuilder
    private var emptyState: some View {
        if !model.searchText.isEmpty {
            if ask.canAsk(model.searchText) {
                AskSammyPage(ask: ask, model: model)
            } else {
                ContentUnavailableView.search(text: model.searchText)
            }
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

/// Notes above the list: that this is a dry run, and apps that need reopening to pick up a change.
private struct Banners: View {
    let model: SettingsModel

    var body: some View {
        VStack(spacing: Design.spacingS) {
            if model.isDryRun {
                GlassNote(
                    Text("Dry run: Sammy reads your Mac but changes nothing."),
                    systemImage: "testtube.2",
                    tint: .yellow,
                    help: Text("Changes you make last until Sammy quits.")
                )
            }
            if !model.needingFullDiskAccess.isEmpty, !model.hidesFullDiskAccessNote {
                GlassNote(
                    Text(model.needingFullDiskAccess.count == 1
                        ? "1 setting needs Full Disk Access."
                        : "\(model.needingFullDiskAccess.count) settings, like Safari's, need Full Disk Access."),
                    systemImage: "lock",
                    help: Text("Safari keeps its settings where only apps with Full Disk Access can read them. Turn on Sammy there, then come back. If they still can't be read, quit and reopen Sammy.")
                ) {
                    Button("Not Now") { model.hidesFullDiskAccessNote = true }
                        .buttonStyle(.glass)
                    Button("Open Full Disk Access") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(.glassProminent)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            if !model.changedSince.isEmpty {
                GlassNote(
                    Text(model.changedSince.count == 1
                        ? "“\(model.changedSince[0].setting.title)” isn't how you set it."
                        : "\(model.changedSince.count) settings aren't how you set them."),
                    systemImage: "arrow.uturn.backward",
                    help: Text("Changed after Sammy set it: \(model.changedSince.map(\.setting.title).formatted(.list(type: .and)))")
                ) {
                    Button("Leave as Is") { model.leaveAsIs() }
                        .buttonStyle(.glass)
                    Button("Apply Again…") { model.reviewChangedSince() }
                        .buttonStyle(.glassProminent)
                        .disabled(model.isReading || model.isApplyingAdmin)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            ForEach(model.appsToReopen, id: \.self) { app in
                GlassNote(Text("\(app.rawValue) uses the change once it's reopened."), systemImage: "arrow.clockwise") {
                    Button("Not Now") { model.dismissReopen(app) }
                        .buttonStyle(.glass)
                    Button("Reopen \(app.rawValue)") { Task { await model.reopen(app) } }
                        .buttonStyle(.glassProminent)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, isShowing ? Design.spacingS : 0)
    }

    private var isShowing: Bool {
        model.isDryRun || !model.changedSince.isEmpty || !model.appsToReopen.isEmpty || (!model.needingFullDiskAccess.isEmpty && !model.hidesFullDiskAccessNote)
    }
}

/// Every change Sammy made, newest first. Each setting's latest change can be undone, or all
/// of them at once.
private struct HistoryList: View {
    let model: SettingsModel
    @State private var confirmsUndoAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("History")
                .font(.headline)
                .padding([.horizontal, .top], Design.spacingL)
                .padding(.bottom, Design.spacingS)
            if model.history.isEmpty {
                Text("Changes Sammy makes show here, so you can undo them.")
                    .foregroundStyle(.secondary)
                    .padding(Design.spacingL)
            } else {
                List(model.history.reversed()) { entry in
                    HStack(spacing: Design.spacingM) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.setting(for: entry)?.title ?? entry.settingID)
                            Text("\(entry.summary) · \(entry.date.formatted(.relative(presentation: .named)))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.canUndo(entry) {
                            Button("Undo") { Task { await model.undo(entry) } }
                                .buttonStyle(.glass)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                .frame(minHeight: 160, maxHeight: 360)
                HStack {
                    Spacer()
                    Button("Undo All…") { confirmsUndoAll = true }
                        .buttonStyle(.glass)
                        .confirmationDialog(model.history.count == 1 ? "Undo 1 change?" : "Undo all \(model.history.count) changes?", isPresented: $confirmsUndoAll) {
                            Button("Undo All") { Task { await model.undoAll() } }
                        } message: {
                            Text("Every setting Sammy changed goes back to how it was before.")
                        }
                }
                .padding(Design.spacingM)
            }
        }
        .frame(width: 380)
        .capsuleControls()
    }
}

/// Admin changes wait here for one administrator password, then apply together.
private struct PendingBar: View {
    let model: SettingsModel
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(
                    text: model.pendingAdmin.count == 1
                        ? String(localized: "1 change isn't applied yet. It needs a password.")
                        : String(localized: "\(model.pendingAdmin.count) changes aren't applied yet. They need a password."),
                    isBusy: model.isApplyingAdmin,
                    systemImage: "lock"
                )
                .help(model.titles(of: model.pendingAdmin))
                Spacer(minLength: Design.spacingS)
                Button("Discard") { model.discardPending() }
                    .buttonStyle(.glass)
                    .disabled(model.isApplyingAdmin)
                Button("Apply Changes…") {
                    Task { await model.applyPending(undoManager: undoManager) }
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.isApplyingAdmin)
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingS)
    }
}

/// Changes that can break things wait here, then apply right before the Mac restarts.
private struct RestartBar: View {
    let model: SettingsModel
    @Environment(\.undoManager) private var undoManager
    @State private var confirms = false

    var body: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(
                    text: model.restartQueue.count == 1
                        ? String(localized: "1 change isn't applied yet. It waits for a restart.")
                        : String(localized: "\(model.restartQueue.count) changes aren't applied yet. They wait for a restart."),
                    systemImage: "restart.circle"
                )
                .help(model.titles(of: model.restartQueue))
                Spacer(minLength: Design.spacingS)
                Button("Discard") { model.discardRestartQueue() }
                    .buttonStyle(.glass)
                    .disabled(model.isApplyingAdmin)
                Button("Restart and Apply…") { confirms = true }
                    .buttonStyle(.glassProminent)
                    .disabled(model.isApplyingAdmin)
                .confirmationDialog("Restart your Mac now?", isPresented: $confirms) {
                    Button("Restart and Apply") {
                        Task { await model.restartAndApply(undoManager: undoManager) }
                    }
                } message: {
                    Text("Sammy changes \(model.titles(of: model.restartQueue)), then restarts the Mac so everything starts fresh with them. Save your work in other apps first.")
                }
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingS)
    }
}

private extension View {
    /// A sidebar row's count, or a small spinner instead while its page is working, so work
    /// that goes on after you click away still shows.
    func rowStatus(count: Int, isBusy: Bool) -> some View {
        badge(isBusy ? 0 : count)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .trailing) {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(Text("Working"))
                }
            }
    }
}
