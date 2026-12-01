import AppKit
import Observation

/// System Junk: caches, logs, used installers, and the like, by kind. Moving them uses the
/// Applications section's Trash and Put Back.
@Observable
final class SystemJunkModel {
    private(set) var items: [JunkItem] = []
    private(set) var sizes: [URL: Int64] = [:]
    private(set) var isFinding = false
    private(set) var hasFound = false
    /// The ticked items, which Move to Trash moves.
    var chosen: Set<URL> = []

    let apps: AppsModel
    @ObservationIgnored private let home: URL
    @ObservationIgnored private let library: URL
    @ObservationIgnored private var task: Task<Void, Never>?

    init(apps: AppsModel, home: URL = FileManager.default.homeDirectoryForCurrentUser, library: URL = URL(fileURLWithPath: "/Library")) {
        self.apps = apps
        self.home = home
        self.library = library
    }

    var sections: [(kind: JunkItem.Kind, items: [JunkItem])] {
        JunkItem.Kind.allCases.compactMap { kind in
            let items = items.filter { $0.kind == kind }
            return items.isEmpty ? nil : (kind, items)
        }
    }

    /// Looks again, then measures. Apps open now keep their caches ticked off.
    func find() {
        guard !isFinding else { return }
        task?.cancel()
        isFinding = true
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let readsProtected = apps.hasFullDiskAccess
        task = Task {
            var found = await Self.find(home: home, library: library, running: running, readsProtected: readsProtected)
            guard !Task.isCancelled else { return }
            // A cache named by bundle ID shows the app's name, unless another row would show the same.
            let caches = found.indices.filter { [.userCaches, .macOSCaches].contains(found[$0].kind) }
            let names = Dictionary(uniqueKeysWithValues: caches.map { ($0, Self.appName(forBundleID: found[$0].title)) })
            let counts = Dictionary(names.map { ($1 ?? found[$0].title, 1) }, uniquingKeysWith: +)
            for (index, name) in names {
                if let name, counts[name] == 1 { found[index].title = name }
            }
            items = found.filter { !apps.isHiddenInDryRun($0.url) }
            sizes = [:]
            chosen = Set(items.filter { !$0.keepsByDefault }.map(\.url))
            isFinding = false
            hasFound = true
            await Measuring.sizes(of: items.map(\.url)) { batch in
                sizes.merge(batch) { $1 }
            }
            // Nothing to gain from an empty folder, or a small one of macOS's.
            let empty = Set(items.filter { item in
                let size = sizes[item.url] ?? 0
                return size == 0 || item.kind == .macOSCaches && size < SystemJunk.smallestMacOSCache
            }.map(\.url))
            items.removeAll { empty.contains($0.url) }
            chosen.subtract(empty)
        }
    }

    func waitForFinding() async {
        await task?.value
    }

    func size(of kind: JunkItem.Kind) -> Int64? {
        total(of: items.filter { $0.kind == kind })
    }

    var totalSize: Int64? { total(of: items) }

    var chosenSize: Int64 {
        items.filter { chosen.contains($0.url) }.reduce(0) { $0 + (sizes[$1.url] ?? 0) }
    }

    /// Moves the ticked items to the Trash as one removal for Put Back, then looks again.
    func remove() async {
        let ticked = items.filter { chosen.contains($0.url) }
        guard !ticked.isEmpty else { return }
        await apps.moveToTrash(
            ticked.map(\.leftover),
            label: String(localized: "System Junk"),
            prompt: String(localized: "Sammy wants to move caches and logs to the Trash."),
            safeFolders: [library.appendingPathComponent("Caches"), library.appendingPathComponent("Logs")]
        )
        isFinding = false
        find()
    }

    private func total(of items: [JunkItem]) -> Int64? {
        guard items.allSatisfy({ sizes[$0.url] != nil }) else { return nil }
        return items.reduce(0) { $0 + (sizes[$1.url] ?? 0) }
    }

    /// A cache folder named by bundle ID, as the app's name.
    private static func appName(forBundleID id: String) -> String? {
        guard id.contains("."), let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    @concurrent private static func find(home: URL, library: URL, running: Set<String>, readsProtected: Bool) async -> [JunkItem] {
        SystemJunk.find(home: home, library: library, running: running, readsProtected: readsProtected)
    }
}
