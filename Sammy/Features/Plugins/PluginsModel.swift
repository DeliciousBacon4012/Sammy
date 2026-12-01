import Foundation
import Observation

/// Plug-ins: what apps and installers added to macOS, by kind. Nothing starts ticked, since
/// each one is something the user may still use. Moving them uses the Applications section's
/// Trash and Put Back, with an administrator password for the system's folders.
@Observable
final class PluginsModel {
    private(set) var items: [PluginItem] = []
    private(set) var sizes: [URL: Int64] = [:]
    private(set) var isFinding = false
    private(set) var hasFound = false
    /// The ticked items, which Move to Trash moves.
    var chosen: Set<URL> = []

    let apps: AppsModel
    @ObservationIgnored private let home: URL
    @ObservationIgnored private let system: URL
    @ObservationIgnored private let runner: any CommandRunning
    @ObservationIgnored private var task: Task<Void, Never>?

    init(
        apps: AppsModel,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        system: URL = URL(fileURLWithPath: "/Library"),
        runner: any CommandRunning = ProcessRunner()
    ) {
        self.apps = apps
        self.home = home
        self.system = system
        self.runner = runner
    }

    /// The items by kind, in the order the kinds are listed.
    var sections: [(kind: PluginItem.Kind, items: [PluginItem])] {
        PluginItem.Kind.allCases.compactMap { kind in
            let items = items.filter { $0.kind == kind }
            return items.isEmpty ? nil : (kind, items)
        }
    }

    /// What can be moved on its own. A Safari extension goes with its app.
    var movable: [PluginItem] { items.filter { $0.app == nil } }

    /// Looks again: reads each plug-in folder, asks pluginkit for Safari extensions, then measures.
    func find() {
        task?.cancel()
        isFinding = true
        task = Task {
            var safari: [PluginItem] = []
            for kind in PluginFinder.safariProtocols {
                guard let output = await runner.run(.pluginkit, ["-mAv", "-p", kind]), output.status == 0 else { continue }
                safari += PluginFinder.safariExtensions(fromPluginKit: output.text).filter { found in !safari.contains { $0.url == found.url } }
            }
            let found = await Self.find(home: home, system: system, safari: safari)
            guard !Task.isCancelled else { return }
            items = found.filter { !apps.isHiddenInDryRun($0.url) }
            sizes = [:]
            chosen = []
            isFinding = false
            hasFound = true
            await Measuring.sizes(of: movable.map(\.url)) { batch in
                sizes.merge(batch) { $1 }
            }
        }
    }

    /// Waits for the search and the sizes, for tests.
    func waitForFinding() async {
        await task?.value
    }

    func size(of kind: PluginItem.Kind) -> Int64? {
        total(of: movable.filter { $0.kind == kind })
    }

    var totalSize: Int64? { total(of: movable) }

    var chosenSize: Int64 {
        items.filter { chosen.contains($0.url) }.reduce(0) { $0 + (sizes[$1.url] ?? 0) }
    }

    /// Moves the ticked items to the Trash, recorded as one removal for Put Back, then looks again.
    func remove() async {
        let ticked = movable.filter { chosen.contains($0.url) }
        guard !ticked.isEmpty else { return }
        await apps.moveToTrash(
            ticked.map(\.leftover),
            label: String(localized: "Plug-ins"),
            prompt: String(localized: "Sammy wants to move plug-ins to the Trash."),
            safeFolders: PluginFinder.systemFolders(system)
        )
        find()
    }

    private func total(of items: [PluginItem]) -> Int64? {
        guard items.allSatisfy({ sizes[$0.url] != nil }) else { return nil }
        return items.reduce(0) { $0 + (sizes[$1.url] ?? 0) }
    }

    @concurrent private static func find(home: URL, system: URL, safari: [PluginItem]) async -> [PluginItem] {
        PluginFinder.find(home: home, system: system, safari: safari)
    }
}
