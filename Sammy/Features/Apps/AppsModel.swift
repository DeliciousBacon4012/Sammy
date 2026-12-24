import Foundation
import Observation

/// The Apps section's state: every installed app, how much space each takes, what the search,
/// sort, and layout leave showing, and the selected app's leftovers. Sort, layout, and how hard
/// to look for leftovers are preferences, kept between launches.
@Observable
final class AppsModel {
    enum Layout: String, CaseIterable, Identifiable {
        case grid, list
        var id: String { rawValue }
        var title: String {
            switch self {
            case .grid: String(localized: "Icons")
            case .list: String(localized: "List")
            }
        }
        var symbol: String {
            switch self {
            case .grid: "square.grid.2x2"
            case .list: "list.bullet"
            }
        }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case name, size
        var id: String { rawValue }
        var title: String {
            switch self {
            case .name: String(localized: "Name")
            case .size: String(localized: "Size")
            }
        }
    }

    private(set) var apps: [AppInfo] = []
    /// Space on disk, filled in as each app is measured.
    private(set) var sizes: [URL: Int64] = [:]
    private(set) var isScanning = false
    private(set) var hasScanned = false
    var searchText = ""
    var selection: AppInfo.ID? {
        didSet { if selection != oldValue { findLeftovers() } }
    }

    /// The selected app and what it left behind, the app first.
    private(set) var leftovers: [Leftover] = []
    private(set) var leftoverSizes: [URL: Int64] = [:]
    private(set) var isFindingLeftovers = false
    /// The ticked items, which Move to Trash moves.
    var chosen: Set<URL> = []
    private(set) var selectedIsRunning = false
    private(set) var isRemoving = false
    /// What Sammy moved to the Trash, oldest first, kept across launches.
    private(set) var removals: [Removal] = []
    var errorMessage: String?
    var hasFullDiskAccess: Bool { services.hasFullDiskAccess }
    var isDryRun: Bool { services.isDryRun }

    var layout: Layout {
        didSet { defaults.set(layout.rawValue, forKey: Keys.layout) }
    }
    var sort: Sort {
        didSet { defaults.set(sort.rawValue, forKey: Keys.sort) }
    }
    /// Apple's own apps in Applications, like Pages and iMovie. Shown unless turned off in Settings.
    var showsAppleApps: Bool {
        didSet {
            defaults.set(showsAppleApps, forKey: Keys.showsAppleApps)
            if !showsAppleApps, selected?.isApple == true { selection = nil }
        }
    }
    var strictness: Strictness {
        didSet {
            defaults.set(strictness.rawValue, forKey: Keys.strictness)
            if strictness != oldValue { findLeftovers() }
        }
    }

    @ObservationIgnored private let services: AppsServices
    /// The folders searched for leftovers, and the only ones the administrator may move from.
    @ObservationIgnored let locations: [LeftoverLocation]
    @ObservationIgnored private var identities: [URL: AppIdentity] = [:]
    @ObservationIgnored private var leftoversTask: Task<Void, Never>?
    @ObservationIgnored private var hasLoadedRemovals = false
    /// In a dry run nothing really moves, so what "moved" is hidden until it's put back.
    @ObservationIgnored private var dryRunRemoved: Set<String> = []
    /// The app folders.
    @ObservationIgnored let roots: [URL]
    @ObservationIgnored private let defaults: UserDefaults
    /// Apps dropped from outside the app folders, like one still in Downloads. Listed until Sammy quits.
    @ObservationIgnored private var dropped: [AppInfo] = []
    @ObservationIgnored private var measuring: Task<Void, Never>?

    private enum Keys {
        static let layout = "apps.layout"
        static let sort = "apps.sort"
        static let strictness = "apps.strictness"
        static let showsAppleApps = "apps.showsAppleApps"
    }

    init(services: AppsServices, roots: [URL] = AppScanner.defaultRoots, locations: [LeftoverLocation] = LeftoverLocation.standard(), defaults: UserDefaults = .standard) {
        self.services = services
        self.roots = roots
        self.locations = locations
        self.defaults = defaults
        layout = defaults.string(forKey: Keys.layout).flatMap(Layout.init(rawValue:)) ?? .grid
        sort = defaults.string(forKey: Keys.sort).flatMap(Sort.init(rawValue:)) ?? .name
        strictness = defaults.string(forKey: Keys.strictness).flatMap(Strictness.init(rawValue:)) ?? .enhanced
        showsAppleApps = defaults.object(forKey: Keys.showsAppleApps) as? Bool ?? true
    }

    /// Finds the apps again, then measures the ones not measured yet, or all of them when
    /// `remeasure` is set, since an app may have been updated.
    func refresh(remeasure: Bool = false) async {
        guard !isScanning else { return }
        isScanning = true
        await loadRemovals()
        let found = await Self.scan(roots).filter { !dryRunRemoved.contains($0.url.path) }
        let foundURLs = Set(found.map(\.url))
        dropped.removeAll { foundURLs.contains($0.url) || !FileManager.default.fileExists(atPath: $0.url.path) }
        apps = found + dropped
        if remeasure { sizes = [:] }
        sizes = sizes.filter { url, _ in apps.contains { $0.url == url } }
        if let selection, !apps.contains(where: { $0.id == selection }) { self.selection = nil }
        isScanning = false
        hasScanned = true
        measureMissing()
    }

    /// Selects dropped apps, adding any from outside the app folders to the list.
    /// Returns false when nothing dropped is an app.
    @discardableResult
    func open(_ urls: [URL]) -> Bool {
        let dropped = urls.filter { $0.pathExtension == "app" }.compactMap(AppScanner.info(at:))
        guard let last = dropped.last else { return false }
        for app in dropped where !apps.contains(where: { $0.url == app.url }) {
            self.dropped.append(app)
            apps.append(app)
        }
        searchText = ""
        selection = last.id
        measureMissing()
        return true
    }

    /// The apps the search leaves, in the chosen order. Apps not measured yet sort last by size.
    var shown: [AppInfo] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let matching = query.isEmpty ? listed : listed.filter {
            $0.name.localizedStandardContains(query) || $0.bundleID?.localizedStandardContains(query) == true
        }
        switch sort {
        case .name:
            return matching.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size:
            return matching.sorted { (sizes[$0.url] ?? -1) > (sizes[$1.url] ?? -1) }
        }
    }

    /// The apps the list shows before searching: every app, or all but Apple's.
    var listed: [AppInfo] {
        showsAppleApps ? apps : apps.filter { !$0.isApple }
    }

    var selected: AppInfo? {
        selection.flatMap { id in apps.first { $0.id == id } }
    }

    func size(of app: AppInfo) -> Int64? { sizes[app.url] }

    /// Every listed app's size together, once all are measured.
    var totalSize: Int64? {
        listed.allSatisfy { sizes[$0.url] != nil } ? listed.reduce(0) { $0 + (sizes[$1.url] ?? 0) } : nil
    }

    /// Reads what Sammy moved to the Trash before, once.
    func loadRemovals() async {
        guard !hasLoadedRemovals else { return }
        hasLoadedRemovals = true
        removals = await services.log.load()
    }

    /// Stops keeping track of past removals. What's in the Trash stays there.
    func forgetRemovals() async {
        removals = []
        await services.log.save(removals)
    }

    /// Waits for the sizes being measured, for tests.
    func waitForSizes() async {
        await measuring?.value
    }

    /// Waits for the selected app's leftovers and their sizes, for tests.
    func waitForLeftovers() async {
        await leftoversTask?.value
    }

    // MARK: Leftovers

    /// Why an item can't be ticked, or nil when it can.
    func unavailableReason(_ item: Leftover) -> String? {
        if item.kind.isProtected, !services.hasFullDiskAccess {
            return String(localized: "Needs Full Disk Access")
        }
        if item.kind == .app, (try? item.url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true {
            return String(localized: "Part of macOS")
        }
        return nil
    }

    func size(of item: Leftover) -> Int64? {
        item.kind == .app ? sizes[item.url] : leftoverSizes[item.url]
    }

    /// The ticked items' size together, once each is measured.
    var chosenSize: Int64 {
        leftovers.filter { chosen.contains($0.url) }.reduce(0) { $0 + (size(of: $1) ?? 0) }
    }

    var choosesApp: Bool {
        leftovers.contains { $0.kind == .app && chosen.contains($0.url) }
    }

    /// Looks again for the selected app's leftovers, after a change of app or strictness.
    func findLeftovers() {
        leftoversTask?.cancel()
        leftovers = []
        leftoverSizes = [:]
        chosen = []
        selectedIsRunning = false
        guard let app = selected else {
            isFindingLeftovers = false
            return
        }
        isFindingLeftovers = true
        let apps = apps
        let known = identities
        let strictness = strictness
        let locations = locations
        leftoversTask = Task {
            let (found, identities) = await Self.leftovers(of: app, apps: apps, known: known, strictness: strictness, locations: locations)
            guard !Task.isCancelled else { return }
            self.identities.merge(identities) { $1 }
            let appItem = Leftover(url: app.url, kind: .app, needsAdmin: LeftoverFinder.needsAdmin(app.url))
            leftovers = [appItem] + found.filter { !dryRunRemoved.contains($0.url.path) }
            // Partial matches and what can't be moved start unticked.
            chosen = Set(leftovers.filter { !$0.isPartial && unavailableReason($0) == nil }.map(\.url))
            isFindingLeftovers = false
            if let bundleID = app.bundleID { selectedIsRunning = await services.running.isRunning(bundleID) }
            // Other apps' containers can't be looked inside without Full Disk Access.
            let measurable = leftovers.filter { $0.kind != .app && unavailableReason($0) == nil }.map(\.url)
            await measure(measurable, into: \.leftoverSizes)
        }
    }

    /// The selected app's files by kind, in the order kinds are listed, with each kind's size.
    var leftoverGroups: [(kind: LeftoverLocation.Kind, items: [Leftover], size: Int64)] {
        Dictionary(grouping: leftovers, by: \.kind).sorted { $0.key < $1.key }.map { kind, items in
            (kind, items, items.compactMap(size(of:)).reduce(0, +))
        }
    }

    /// The selected app's logs, caches, crash reports, saved window state, and temporary files:
    /// the app makes them again as needed, so clearing them keeps it working.
    var clearable: [Leftover] {
        let kinds: Set<LeftoverLocation.Kind> = [.caches, .logs, .crashReports, .savedState, .temporary]
        return leftovers.filter { kinds.contains($0.kind) && unavailableReason($0) == nil }
    }

    var clearableSize: Int64 { clearable.compactMap(size(of:)).reduce(0, +) }

    /// Moves the selected app's logs and caches to the Trash in one step, for Put Back like the rest.
    func clearLogsAndCaches() async {
        guard let app = selected, !isRemoving else { return }
        let items = clearable
        guard !items.isEmpty else { return }
        await moveToTrash(items, label: String(localized: "\(app.name)'s logs and caches"),
                          prompt: String(localized: "Sammy wants to move \(app.name)'s logs and caches to the Trash."))
        findLeftovers()
    }

    /// Moves the ticked items to the Trash: what Sammy can move at once, then the rest after
    /// one administrator password. Quits the app first if it's open and being removed.
    func remove() async {
        guard let app = selected, !isRemoving else { return }
        let items = leftovers.filter { chosen.contains($0.url) && unavailableReason($0) == nil }
        guard !items.isEmpty else { return }
        if items.contains(where: { $0.kind == .app }), let bundleID = app.bundleID, await services.running.isRunning(bundleID) {
            guard await services.running.quit(bundleID) else {
                errorMessage = String(localized: "\(app.name) didn't quit, so nothing was moved. Quit it, then try again.")
                return
            }
        }
        await moveToTrash(items, label: app.name, prompt: String(localized: "Sammy wants to move \(app.name) and its files to the Trash."))
        await refresh()
        findLeftovers()
    }

    /// Moves items to the Trash: what Sammy can move at once, then the rest after one
    /// administrator password. Records them under `label` for Put Back.
    /// - Parameter safeFolders: more folders an administrator may move things out of, beyond
    ///   the Library folders searched for leftovers and the app folders.
    func moveToTrash(_ items: [Leftover], label: String, prompt: String, safeFolders: [URL] = []) async {
        guard !items.isEmpty, !isRemoving else { return }
        isRemoving = true
        var moved: [Removal.Item] = []
        var forAdmin: [Leftover] = []
        for item in items {
            let owner = Self.owner(of: item.url)
            guard !item.needsAdmin, let trashed = try? await Self.trash(item.url, with: services.trash) else {
                // macOS may refuse even what looked movable; those go to the administrator too.
                forAdmin.append(item)
                continue
            }
            moved.append(Removal.Item(original: item.url.path, trashed: trashed.path, byAdmin: false, owner: owner.user, group: owner.group))
        }
        var failed = 0
        var canceled = false
        if !forAdmin.isEmpty {
            var taken: Set<String> = []
            let safeRoots = locations.map(\.url) + roots + safeFolders
            let planned = forAdmin.filter { Self.isSafeToMove($0, roots: safeRoots) }.map { item in
                let destination = Self.trashDestination(for: item.url.lastPathComponent, in: services.trash.folder, taken: &taken)
                return (item: item, destination: destination, owner: Self.owner(of: item.url))
            }
            failed += forAdmin.count - planned.count
            let steps = planned.map { [AdminCommand.moveToTrash(path: $0.item.url.path, destination: $0.destination, user: Int(getuid()))] }
            if !steps.isEmpty {
                do {
                    let results = try await services.admin.run(steps, prompt: prompt)
                    for (plan, worked) in zip(planned, results) {
                        if worked {
                            moved.append(Removal.Item(original: plan.item.url.path, trashed: plan.destination, byAdmin: true, owner: plan.owner.user, group: plan.owner.group))
                        } else {
                            failed += 1
                        }
                    }
                } catch {
                    canceled = (error as? AdminError) == .canceled
                    failed += planned.count
                }
            }
        }
        if !moved.isEmpty {
            removals.append(Removal(appName: label, date: .now, items: moved))
            await services.log.save(removals)
            if services.isDryRun { dryRunRemoved.formUnion(moved.map(\.original)) }
        }
        if canceled {
            errorMessage = failed == 1
                ? String(localized: "The administrator password wasn't entered, so 1 item in a system folder wasn't moved.")
                : String(localized: "The administrator password wasn't entered, so \(failed) items in system folders weren't moved.")
        } else if failed > 0 {
            errorMessage = failed == 1 ? String(localized: "1 item couldn't be moved to the Trash.") : String(localized: "\(failed) items couldn't be moved to the Trash.")
        }
        isRemoving = false
    }

    /// Moves everything from one Move to Trash back where it was.
    func putBack(_ removal: Removal) async {
        guard !isRemoving else { return }
        isRemoving = true
        var left: [Removal.Item] = []
        let byAdmin = removal.items.filter(\.byAdmin)
        for item in removal.items where !item.byAdmin {
            do {
                try await Self.putBack(item, with: services.trash)
            } catch {
                left.append(item)
            }
        }
        if !byAdmin.isEmpty {
            let steps = byAdmin.map { [AdminCommand.putBack(path: $0.trashed, destination: $0.original, owner: $0.owner, group: $0.group)] }
            do {
                let results = try await services.admin.run(steps, prompt: String(localized: "Sammy wants to put \(removal.appName)'s files back."))
                left += zip(byAdmin, results).filter { !$0.1 }.map(\.0)
            } catch {
                left += byAdmin
            }
        }
        if let index = removals.firstIndex(where: { $0.id == removal.id }) {
            if left.isEmpty { removals.remove(at: index) } else { removals[index].items = left }
            await services.log.save(removals)
        }
        if services.isDryRun {
            let back = Set(removal.items.map(\.original)).subtracting(left.map(\.original))
            dryRunRemoved.subtract(back)
        }
        if !left.isEmpty {
            errorMessage = left.count == 1
                ? String(localized: "1 item couldn't go back. It may have been emptied from the Trash, or something else is in its place now.")
                : String(localized: "\(left.count) items couldn't go back. They may have been emptied from the Trash, or something else is in their place now.")
        }
        isRemoving = false
        await refresh()
        // Shows the app that came back, with its files.
        let originals = Set(removal.items.map(\.original))
        if let app = apps.first(where: { originals.contains($0.url.path) }) {
            selection = app.id
        } else {
            findLeftovers()
        }
    }

    /// Deletes everything from one Move to Trash for good, so it can't be put back. Only paths
    /// inside the Trash are touched; what's already gone from it is simply forgotten.
    func erase(_ removal: Removal) async {
        guard !isRemoving else { return }
        isRemoving = true
        let folder = services.trash.folder
        var left: [Removal.Item] = []
        let inTrash = removal.items.filter { Self.isInTrash($0.trashed, folder: folder) }
        left += removal.items.filter { !Self.isInTrash($0.trashed, folder: folder) }
        let present = inTrash.filter { FileManager.default.fileExists(atPath: $0.trashed) || services.isDryRun }
        for item in present where !item.byAdmin {
            do {
                try await Self.erase(item, with: services.trash)
            } catch {
                left.append(item)
            }
        }
        let byAdmin = present.filter(\.byAdmin)
        if !byAdmin.isEmpty {
            do {
                let results = try await services.admin.run(byAdmin.map { [AdminCommand.eraseFromTrash(path: $0.trashed)] }, prompt: String(localized: "Sammy wants to erase \(removal.appName)'s files from the Trash."))
                left += zip(byAdmin, results).filter { !$0.1 }.map(\.0)
            } catch {
                left += byAdmin
            }
        }
        if let index = removals.firstIndex(where: { $0.id == removal.id }) {
            if left.isEmpty { removals.remove(at: index) } else { removals[index].items = left }
            await services.log.save(removals)
        }
        if !left.isEmpty {
            errorMessage = left.count == 1
                ? String(localized: "1 item couldn't be erased. It's still in the Trash.")
                : String(localized: "\(left.count) items couldn't be erased. They're still in the Trash.")
        }
        isRemoving = false
    }

    /// Whether a path is inside the Trash folder, written out in full, with no way out of it.
    nonisolated static func isInTrash(_ path: String, folder: URL) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard path.hasPrefix("/"), !url.pathComponents.contains(".."), !url.pathComponents.contains(".") else { return false }
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().path
        let trash = folder.resolvingSymlinksInPath().path
        return parent == trash || parent.hasPrefix(trash + "/")
    }

    /// Only items under the searched folders, or an app bundle, ever go to the administrator.
    nonisolated static func isSafeToMove(_ item: Leftover, roots: [URL]) -> Bool {
        let path = item.url.path
        let components = item.url.pathComponents
        guard item.url.isFileURL, path.hasPrefix("/"), !components.contains(".."), !components.contains(".") else { return false }
        // ["/", "Applications", "Alpha.app"]: an app inside a folder, never a folder itself.
        if item.kind == .app { return item.url.pathExtension == "app" && components.count >= 3 }
        // Compared with links resolved, so /var and /private/var read the same; the item itself
        // isn't resolved, so a link never leads the move somewhere else.
        let folder = item.url.deletingLastPathComponent().resolvingSymlinksInPath().path
        return roots.contains { (folder + "/").hasPrefix($0.resolvingSymlinksInPath().path + "/") }
    }

    /// A name in the Trash nothing has yet: "Firefox.app", then "Firefox 2.app", and so on.
    nonisolated static func trashDestination(for name: String, in folder: URL, taken: inout Set<String>) -> String {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var number = 2
        while taken.contains(candidate) || FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)"
            number += 1
        }
        taken.insert(candidate)
        return folder.appendingPathComponent(candidate).path
    }

    private nonisolated static func owner(of url: URL) -> (user: Int, group: Int) {
        let attributes = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        return ((attributes[.ownerAccountID] as? NSNumber)?.intValue ?? Int(getuid()),
                (attributes[.groupOwnerAccountID] as? NSNumber)?.intValue ?? Int(getgid()))
    }

    @concurrent private static func trash(_ url: URL, with trash: any Trashing) async throws -> URL {
        try trash.trash(url)
    }

    @concurrent private static func erase(_ item: Removal.Item, with trash: any Trashing) async throws {
        try trash.erase(URL(fileURLWithPath: item.trashed))
    }

    @concurrent private static func putBack(_ item: Removal.Item, with trash: any Trashing) async throws {
        try trash.putBack(URL(fileURLWithPath: item.trashed), to: URL(fileURLWithPath: item.original))
    }

    @concurrent private static func leftovers(of app: AppInfo, apps: [AppInfo], known: [URL: AppIdentity], strictness: Strictness, locations: [LeftoverLocation]) async -> ([Leftover], [URL: AppIdentity]) {
        let identities = read(apps, known: known)
        let me = identities[app.url] ?? AppIdentity.read(app)
        let others = apps.compactMap { identities[$0.url] }
        return (LeftoverFinder.find(for: me, among: others, strictness: strictness, locations: locations), identities)
    }

    /// Every installed app's IDs, team, and groups, read once each, for telling whose files are whose.
    func installedIdentities() async -> [AppIdentity] {
        if !hasScanned { await refresh() }
        return await identities(of: apps)
    }

    /// The identities of these apps, read once each and remembered, so an app's can still be
    /// looked up after it's gone.
    func identities(of list: [AppInfo]) async -> [AppIdentity] {
        let known = identities
        identities = await Self.identities(of: list, known: known)
        return list.compactMap { identities[$0.url] }
    }

    func rememberedIdentity(of app: AppInfo) -> AppIdentity? {
        identities[app.url]
    }

    /// Whether a dry run pretended to move the item, so it's left out until it's put back.
    func isRunning(_ bundleID: String) async -> Bool {
        await services.running.isRunning(bundleID)
    }

    func isHiddenInDryRun(_ url: URL) -> Bool {
        dryRunRemoved.contains(url.path)
    }

    @concurrent private static func identities(of apps: [AppInfo], known: [URL: AppIdentity]) async -> [URL: AppIdentity] {
        read(apps, known: known)
    }

    private nonisolated static func read(_ apps: [AppInfo], known: [URL: AppIdentity]) -> [URL: AppIdentity] {
        var identities = known
        for app in apps where identities[app.url] == nil {
            identities[app.url] = AppIdentity.read(app)
        }
        return identities
    }

    // MARK: Sizes

    private func measureMissing() {
        let missing = apps.filter { sizes[$0.url] == nil }.map(\.url)
        guard !missing.isEmpty else { return }
        let previous = measuring
        measuring = Task {
            await previous?.value
            await measure(missing.filter { sizes[$0] == nil }, into: \.sizes)
        }
    }

    private func measure(_ urls: [URL], into sizes: ReferenceWritableKeyPath<AppsModel, [URL: Int64]>) async {
        await Measuring.sizes(of: urls) { self[keyPath: sizes].merge($0) { $1 } }
    }

    @concurrent private static func scan(_ roots: [URL]) async -> [AppInfo] {
        AppScanner.scan(roots)
    }

}
