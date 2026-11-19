import AppKit
import Observation
import OSLog

/// The settings list's state: what each setting reads as, and what the search and Filter menu
/// leave showing. The filters are preferences, so they're kept between launches.
@Observable
final class SettingsModel {
    /// The sidebar's choices.
    enum SidebarItem: Hashable {
        case all
        case category(Category)
    }

    /// Which settings to show by their state on this Mac.
    enum Show: String, CaseIterable, Identifiable {
        case everything
        /// Changed from macOS's own value.
        case changed
        /// Not set the way Sammy suggests.
        case notSuggested

        var id: String { rawValue }

        var title: String {
            switch self {
            case .everything: String(localized: "All Settings")
            case .changed: String(localized: "Changed from macOS Default")
            case .notSuggested: String(localized: "Not Set as Suggested")
            }
        }
    }

    private(set) var readings: [String: Reading] = [:]
    private(set) var isReading = false
    /// Every change made, oldest first, kept across launches.
    private(set) var history: [HistoryEntry] = []
    /// Regular apps that pick up a change only once they're reopened.
    private(set) var appsToReopen: [RelaunchedApp] = []
    var errorMessage: String?
    let isDryRun: Bool
    var searchText = ""
    var selection: SidebarItem = .all

    /// Show only settings with any of these tags. Empty shows every tag.
    var selectedTags: Set<Tag> {
        didSet { defaults.set(selectedTags.map(\.rawValue).sorted(), forKey: Keys.tags) }
    }
    /// Show only these ratings. Empty shows every rating.
    var selectedRatings: Set<Rating> {
        didSet { defaults.set(selectedRatings.map(\.rawValue).sorted(), forKey: Keys.ratings) }
    }
    var show: Show {
        didSet { defaults.set(show.rawValue, forKey: Keys.show) }
    }

    @ObservationIgnored private let services: SammyServices
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let catalog: [Setting]
    @ObservationIgnored private var hasLoadedHistory = false
    @ObservationIgnored private var pendingRelaunch: Set<RelaunchedApp> = []
    @ObservationIgnored private var relaunchTask: Task<Void, Never>?

    private enum Keys {
        static let tags = "filter.tags"
        static let ratings = "filter.ratings"
        static let show = "filter.show"
    }

    init(services: SammyServices, defaults: UserDefaults = .standard, catalog: [Setting] = Catalog.all) {
        self.services = services
        isDryRun = services.isDryRun
        self.defaults = defaults
        self.catalog = catalog
        selectedTags = Set((defaults.stringArray(forKey: Keys.tags) ?? []).compactMap(Tag.init(rawValue:)))
        selectedRatings = Set((defaults.stringArray(forKey: Keys.ratings) ?? []).compactMap(Rating.init(rawValue:)))
        show = defaults.string(forKey: Keys.show).flatMap(Show.init(rawValue:)) ?? .everything
    }

    /// Reads every setting again, for when something may have changed it outside Sammy.
    func refresh() async {
        guard !isReading else { return }
        isReading = true
        if !hasLoadedHistory {
            hasLoadedHistory = true
            history = await services.history.load()
        }
        readings = await services.reader.readAll(catalog)
        isReading = false
    }

    // MARK: Changing settings

    /// Why a setting can't be changed right now, or nil when it can.
    func blocker(for setting: Setting) -> String? {
        if case .unknown(.needsFullDiskAccess) = readings[setting.id] {
            return String(localized: "Sammy needs Full Disk Access to change this.")
        }
        if setting.needsAdmin {
            return String(localized: "Needs an administrator password, which Sammy doesn't ask for yet.")
        }
        if setting.waitsForRestart {
            return String(localized: "Waits for a restart to apply. The restart queue isn't built yet.")
        }
        if setting.needs.contains(.loginPassword) {
            return String(localized: "Needs your login password, which Sammy doesn't ask for yet.")
        }
        guard SettingsApplier.supports(setting) else { return String(localized: "Sammy can't change this yet.") }
        switch readings[setting.id] {
        case nil: return String(localized: "Still reading this setting.")
        case .unknown: return String(localized: "Sammy couldn't read this setting.")
        default: return nil
        }
    }

    /// Changes a setting, records how to undo it, and restarts what needs restarting. `value` is
    /// in the control's stored form, or nil for an action.
    func change(_ setting: Setting, to value: Value?, undoManager: UndoManager?) async {
        guard blocker(for: setting) == nil else { return }
        let applier = services.applier
        do {
            let restores = try await Task.detached { try applier.apply(setting, to: value) }.value
            let entry = HistoryEntry(settingID: setting.id, value: value, summary: Self.summary(of: value, for: setting), restores: restores)
            history.append(entry)
            await services.history.save(history)
            registerUndo(of: entry, setting: setting, undoManager: undoManager)
            await reread(setting)
            scheduleRelaunch(setting.relaunches)
        } catch {
            Log.apply.error("Couldn't change \(setting.id, privacy: .public): \(error.logCode, privacy: .public)")
            errorMessage = error.localizedDescription
        }
    }

    /// Puts back what a change overwrote. Only a setting's latest change can be undone.
    func undo(_ entry: HistoryEntry, undoManager: UndoManager? = nil) async {
        guard canUndo(entry), let setting = catalog.first(where: { $0.id == entry.settingID }) else { return }
        let applier = services.applier
        do {
            try await Task.detached { try applier.undo(entry.restores) }.value
            history.removeAll { $0.id == entry.id }
            await services.history.save(history)
            // Redo applies the same change again, copying what it overwrites afresh.
            undoManager?.registerUndo(withTarget: self) { model in
                Task { @MainActor in await model.change(setting, to: entry.value, undoManager: undoManager) }
            }
            undoManager?.setActionName(setting.title)
            await reread(setting)
            scheduleRelaunch(setting.relaunches)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Undoes every change, newest first.
    func undoAll() async {
        let applier = services.applier
        var relaunches: Set<RelaunchedApp> = []
        for entry in history.reversed() {
            do {
                try await Task.detached { try applier.undo(entry.restores) }.value
                history.removeAll { $0.id == entry.id }
                relaunches.formUnion(catalog.first { $0.id == entry.settingID }?.relaunches ?? [])
            } catch {
                errorMessage = error.localizedDescription
                break
            }
        }
        await services.history.save(history)
        await refresh()
        scheduleRelaunch(relaunches)
    }

    /// Each setting's latest change, the only one of its changes that can be undone.
    func canUndo(_ entry: HistoryEntry) -> Bool {
        history.last { $0.settingID == entry.settingID }?.id == entry.id
    }

    func setting(for entry: HistoryEntry) -> Setting? {
        catalog.first { $0.id == entry.settingID }
    }

    /// Quits a regular app politely, then opens it again, so it reads its new settings.
    func reopen(_ app: RelaunchedApp) async {
        appsToReopen.removeAll { $0 == app }
        guard let bundleID = app.bundleIdentifier else { return }
        if isDryRun {
            Log.apply.info("Dry run: would reopen \(app.rawValue, privacy: .public)")
            return
        }
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
              let url = running.bundleURL
        else { return }
        running.terminate()
        for _ in 0..<100 where !running.isTerminated {
            try? await Task.sleep(for: .milliseconds(100))
        }
        // Still open means it asked about unsaved work; leave it to the person.
        guard running.isTerminated else { return }
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func dismissReopen(_ app: RelaunchedApp) {
        appsToReopen.removeAll { $0 == app }
    }

    private func registerUndo(of entry: HistoryEntry, setting: Setting, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            Task { @MainActor in await model.undo(entry, undoManager: undoManager) }
        }
        undoManager?.setActionName(setting.title)
    }

    private func reread(_ setting: Setting) async {
        readings[setting.id] = await services.reader.reading(of: setting)
    }

    /// Changes come in bursts; this restarts the Dock or Finder once for all of them.
    private func scheduleRelaunch(_ apps: Set<RelaunchedApp>) {
        guard !apps.isEmpty else { return }
        pendingRelaunch.formUnion(apps)
        relaunchTask?.cancel()
        relaunchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled else { return }
            let apps = pendingRelaunch
            pendingRelaunch = []
            await services.relauncher.relaunch(apps)
            for app in apps.sorted(by: { $0.rawValue < $1.rawValue }) where app.isRegularApp && !appsToReopen.contains(app) {
                if let id = app.bundleIdentifier, !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
                    appsToReopen.append(app)
                }
            }
        }
    }

    private static func summary(of value: Value?, for setting: Setting) -> String {
        if let value { return ValueLabel.text(value, for: setting) }
        if case .action(let button) = setting.control { return button }
        return ""
    }

    // MARK: What's shown

    var isFiltered: Bool {
        !selectedTags.isEmpty || !selectedRatings.isEmpty || show != .everything
    }

    func showEverything() {
        selectedTags = []
        selectedRatings = []
        show = .everything
    }

    /// The categories the list shows, each with its settings, after the sidebar, search, and filters.
    var shownCategories: [(category: Category, settings: [Setting])] {
        let categories: [Category] = switch selection {
        case .all: Category.allCases
        case .category(let category): [category]
        }
        let matching = catalog.filter(passes)
        return categories.compactMap { category in
            let settings = matching.filter { $0.category == category }
            return settings.isEmpty ? nil : (category, settings)
        }
    }

    var shownCount: Int {
        shownCategories.reduce(0) { $0 + $1.settings.count }
    }

    /// How many of a category's settings pass the search and filters, for the sidebar.
    func count(in category: Category) -> Int {
        catalog.filter { $0.category == category && passes($0) }.count
    }

    var totalCount: Int {
        catalog.filter(passes).count
    }

    /// How many settings carry a tag, or a rating, for the Filter menu.
    func count(of tag: Tag) -> Int { catalog.filter { $0.tags.contains(tag) }.count }
    func count(of rating: Rating) -> Int { catalog.filter { $0.rating == rating }.count }

    func passes(_ setting: Setting) -> Bool {
        guard selectedTags.isEmpty || !setting.tags.isDisjoint(with: selectedTags),
              selectedRatings.isEmpty || selectedRatings.contains(setting.rating)
        else { return false }
        switch show {
        case .everything: break
        case .changed: guard isChanged(setting) else { return false }
        case .notSuggested: guard differsFromSuggestion(setting) else { return false }
        }
        return matchesSearch(setting)
    }

    // MARK: A setting's state

    func reading(of setting: Setting) -> Reading? {
        readings[setting.id]
    }

    /// Changed from macOS's own value. Actions count once they're done.
    func isChanged(_ setting: Setting) -> Bool {
        switch readings[setting.id] {
        case .value(_, let isDefault): !isDefault
        case .action(let done): done
        default: false
        }
    }

    /// Not set the way Sammy suggests. Unknown readings don't count either way.
    func differsFromSuggestion(_ setting: Setting) -> Bool {
        switch readings[setting.id] {
        case .value(let value, _):
            guard let suggested = setting.suggested else { return false }
            return !value.matches(suggested)
        case .notSet:
            return setting.suggested != nil
        case .action(let done):
            return !done
        case .unknown, nil:
            return false
        }
    }

    // MARK: Search

    /// Every word typed has to appear in the title, note, category, a tag, or the key itself,
    /// so "autohide-delay" finds the setting too.
    private func matchesSearch(_ setting: Setting) -> Bool {
        let words = searchText.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let text = Self.searchText(for: setting)
        return words.allSatisfy { text.contains($0) }
    }

    private static func searchText(for setting: Setting) -> String {
        var parts = [setting.title, setting.note, setting.category.title, setting.rating.title] + setting.tags.map(\.title)
        if case .preference(let key) = setting.storage {
            parts += [key.domain, key.key]
        }
        return parts.joined(separator: " ").lowercased()
    }
}
