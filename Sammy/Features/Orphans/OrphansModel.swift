import Foundation
import Observation

/// Orphaned Files: what deleted apps left behind, grouped by the app ID the files are named
/// with. While Sammy is open it also watches the app folders, so an app the user removes is
/// offered for clean-up right away, its files found by name as well as ID. Moving them uses
/// the Applications section's Trash and Put Back.
@Observable
final class OrphansModel {
    private(set) var groups: [OrphanGroup] = []
    private(set) var sizes: [URL: Int64] = [:]
    private(set) var isFinding = false
    private(set) var hasFound = false
    /// The ticked items, which Move to Trash moves.
    var chosen: Set<URL> = []
    /// Apps that left while Sammy watched and still have files here, newest last. Kept between launches.
    private(set) var departures: [Departure] = []

    /// Whether to watch the app folders. On unless turned off in Settings.
    var watchesForRemovedApps: Bool {
        didSet {
            defaults.set(watchesForRemovedApps, forKey: Keys.watches)
            updateWatching()
        }
    }

    let apps: AppsModel
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let watcher: (any AppWatching)?
    @ObservationIgnored private let notifier: any LeftoverNotifying
    @ObservationIgnored private let isKnownApp: @Sendable (String) -> Bool
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The apps in the folders at the last look, to tell which left.
    @ObservationIgnored private var lastSeen: [AppInfo]?
    @ObservationIgnored private var priming: Task<Void, Never>?

    private enum Keys {
        static let watches = "orphans.watchesForRemovedApps"
        static let departures = "orphans.departures"
    }

    init(
        apps: AppsModel,
        defaults: UserDefaults = .standard,
        watcher: (any AppWatching)? = nil,
        notifier: any LeftoverNotifying = DryRunNotifier(),
        isKnownApp: @escaping @Sendable (String) -> Bool = LaunchServicesApps.has
    ) {
        self.apps = apps
        self.defaults = defaults
        self.watcher = watcher
        self.notifier = notifier
        self.isKnownApp = isKnownApp
        watchesForRemovedApps = defaults.object(forKey: Keys.watches) as? Bool ?? true
        departures = defaults.data(forKey: Keys.departures).flatMap { try? JSONDecoder().decode([Departure].self, from: $0) } ?? []
        updateWatching()
    }

    var items: [Leftover] { groups.flatMap(\.items) }

    /// Departures still offered in the menu bar.
    var newDepartures: [Departure] { departures.filter(\.isNew) }

    /// Looks again: reads every installed app, then every Library folder, then measures what's found.
    func find() {
        task?.cancel()
        isFinding = true
        task = Task {
            let installed = await apps.installedIdentities()
            let departed = departures.map(\.identity)
            let found = await Self.find(installed: installed, departed: departed, locations: apps.locations, isKnownApp: isKnownApp)
            guard !Task.isCancelled else { return }
            groups = found.compactMap { group in
                var group = group
                group.items.removeAll { apps.isHiddenInDryRun($0.url) }
                return group.items.isEmpty ? nil : group
            }
            // A departed app whose files are all gone, or that's back, has nothing left to offer.
            let listed = Set(groups.map { $0.id.lowercased() })
            forgetDepartures { !listed.contains($0.id.lowercased()) }
            sizes = [:]
            // Doubtful groups and what can't be moved start unticked.
            chosen = Set(items.filter { !$0.isPartial && apps.unavailableReason($0) == nil }.map(\.url))
            isFinding = false
            hasFound = true
            await Measuring.sizes(of: items.filter { apps.unavailableReason($0) == nil }.map(\.url)) { batch in
                sizes.merge(batch) { $1 }
            }
        }
    }

    /// Waits for the search and the sizes, for tests.
    func waitForFinding() async {
        await task?.value
    }

    func size(of group: OrphanGroup) -> Int64? {
        let measurable = group.items.filter { apps.unavailableReason($0) == nil }
        guard measurable.allSatisfy({ sizes[$0.url] != nil }) else { return nil }
        return measurable.reduce(0) { $0 + (sizes[$1.url] ?? 0) }
    }

    var totalSize: Int64? {
        let measurable = items.filter { apps.unavailableReason($0) == nil }
        guard measurable.allSatisfy({ sizes[$0.url] != nil }) else { return nil }
        return measurable.reduce(0) { $0 + (sizes[$1.url] ?? 0) }
    }

    var chosenSize: Int64 {
        items.filter { chosen.contains($0.url) }.reduce(0) { $0 + (sizes[$1.url] ?? 0) }
    }

    /// How many groups have a ticked item.
    var chosenGroupCount: Int {
        groups.filter { $0.items.contains { chosen.contains($0.url) } }.count
    }

    /// Ticks or unticks every movable item in a group.
    func choose(_ group: OrphanGroup, _ ticked: Bool) {
        let urls = group.items.filter { apps.unavailableReason($0) == nil }.map(\.url)
        if ticked { chosen.formUnion(urls) } else { chosen.subtract(urls) }
    }

    /// Moves the ticked items to the Trash, recorded as one removal for Put Back, then looks again.
    func remove() async {
        let ticked = items.filter { chosen.contains($0.url) && apps.unavailableReason($0) == nil }
        guard !ticked.isEmpty else { return }
        await apps.moveToTrash(
            ticked,
            label: String(localized: "Orphaned Files"),
            prompt: String(localized: "Sammy wants to move orphaned files to the Trash.")
        )
        find()
    }

    // MARK: Watching for removed apps

    /// Stops offering departures in the menu bar. Their files stay in Orphaned Files.
    func putOff(_ departures: [Departure]) {
        let ids = Set(departures.map(\.id))
        for index in self.departures.indices where ids.contains(self.departures[index].id) {
            self.departures[index].isNew = false
        }
        saveDepartures()
    }

    /// Looks at the app folders again and offers any app that left with files behind.
    func appsChanged() async {
        await priming?.value
        let after = await Self.scan(apps.roots)
        let before = lastSeen ?? after
        lastSeen = after
        // Read now, while any new app is still there to read.
        _ = await apps.identities(of: after)
        let gone = OrphanFinder.departures(before: before, after: after, isKnownApp: isKnownApp)
        guard !gone.isEmpty else { return }
        let installed = await apps.identities(of: after)
        for app in gone {
            guard let identity = apps.rememberedIdentity(of: app) else { continue }
            let count = await Self.leftovers(of: identity, installed: installed, locations: apps.locations)
            guard count > 0 else { continue }
            let departure = Departure(identity: identity, date: .now, fileCount: count)
            departures.removeAll { $0.id == departure.id }
            departures.append(departure)
            await notifier.leftovers(of: identity.name, count: count)
        }
        saveDepartures()
        if hasFound { find() }
    }

    private func updateWatching() {
        guard let watcher else { return }
        guard watchesForRemovedApps else {
            watcher.stop()
            priming?.cancel()
            lastSeen = nil
            return
        }
        // Each app's IDs are read up front, since they can't be read once it's gone.
        priming = Task {
            let found = await Self.scan(apps.roots)
            lastSeen = found
            _ = await apps.identities(of: found)
        }
        watcher.start(apps.roots) { [weak self] in
            Task { await self?.appsChanged() }
        }
    }

    private func forgetDepartures(where gone: (Departure) -> Bool) {
        let before = departures.count
        departures.removeAll(where: gone)
        if departures.count != before { saveDepartures() }
    }

    private func saveDepartures() {
        defaults.set(try? JSONEncoder().encode(departures), forKey: Keys.departures)
    }

    @concurrent private static func scan(_ roots: [URL]) async -> [AppInfo] {
        AppScanner.scan(roots)
    }

    @concurrent private static func leftovers(of identity: AppIdentity, installed: [AppIdentity], locations: [LeftoverLocation]) async -> Int {
        LeftoverFinder.find(for: identity, among: installed, strictness: .enhanced, locations: locations).count
    }

    @concurrent private static func find(installed: [AppIdentity], departed: [AppIdentity], locations: [LeftoverLocation], isKnownApp: @Sendable (String) -> Bool) async -> [OrphanGroup] {
        let groups = OrphanFinder.find(installed: installed, locations: locations, isKnownApp: isKnownApp)
        return OrphanFinder.merge(groups, departed: departed, installed: installed, locations: locations)
    }
}
