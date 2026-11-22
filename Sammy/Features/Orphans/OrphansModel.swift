import Foundation
import Observation

/// Orphaned Files: what deleted apps left behind, grouped by the app ID the files are named
/// with. Moving them uses the Applications section's Trash and Put Back.
@Observable
final class OrphansModel {
    private(set) var groups: [OrphanGroup] = []
    private(set) var sizes: [URL: Int64] = [:]
    private(set) var isFinding = false
    private(set) var hasFound = false
    /// The ticked items, which Move to Trash moves.
    var chosen: Set<URL> = []

    let apps: AppsModel
    @ObservationIgnored private let isKnownApp: @Sendable (String) -> Bool
    @ObservationIgnored private var task: Task<Void, Never>?

    init(apps: AppsModel, isKnownApp: @escaping @Sendable (String) -> Bool = LaunchServicesApps.has) {
        self.apps = apps
        self.isKnownApp = isKnownApp
    }

    var items: [Leftover] { groups.flatMap(\.items) }

    /// Looks again: reads every installed app, then every Library folder, then measures what's found.
    func find() {
        task?.cancel()
        isFinding = true
        task = Task {
            let installed = await apps.installedIdentities()
            let found = await Self.find(installed: installed, locations: apps.locations, isKnownApp: isKnownApp)
            guard !Task.isCancelled else { return }
            groups = found.compactMap { group in
                var group = group
                group.items.removeAll { apps.isHiddenInDryRun($0.url) }
                return group.items.isEmpty ? nil : group
            }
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

    @concurrent private static func find(installed: [AppIdentity], locations: [LeftoverLocation], isKnownApp: @Sendable (String) -> Bool) async -> [OrphanGroup] {
        OrphanFinder.find(installed: installed, locations: locations, isKnownApp: isKnownApp)
    }
}
