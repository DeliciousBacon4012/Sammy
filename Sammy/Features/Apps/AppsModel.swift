import Foundation
import Observation

/// The Apps section's state: every installed app, how much space each takes, and what the
/// search, sort, and layout leave showing. Sort and layout are preferences, kept between launches.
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
    var selection: AppInfo.ID?

    var layout: Layout {
        didSet { defaults.set(layout.rawValue, forKey: Keys.layout) }
    }
    var sort: Sort {
        didSet { defaults.set(sort.rawValue, forKey: Keys.sort) }
    }

    @ObservationIgnored private let roots: [URL]
    @ObservationIgnored private let defaults: UserDefaults
    /// Apps dropped from outside the app folders, like one still in Downloads. Listed until Sammy quits.
    @ObservationIgnored private var dropped: [AppInfo] = []
    @ObservationIgnored private var measuring: Task<Void, Never>?
    /// How many apps are measured at once: enough to finish quickly, few enough to leave the disk to everything else.
    private static let measuredAtOnce = 4

    private enum Keys {
        static let layout = "apps.layout"
        static let sort = "apps.sort"
    }

    init(roots: [URL] = AppScanner.defaultRoots, defaults: UserDefaults = .standard) {
        self.roots = roots
        self.defaults = defaults
        layout = defaults.string(forKey: Keys.layout).flatMap(Layout.init(rawValue:)) ?? .grid
        sort = defaults.string(forKey: Keys.sort).flatMap(Sort.init(rawValue:)) ?? .name
    }

    /// Finds the apps again, then measures the ones not measured yet, or all of them when
    /// `remeasure` is set, since an app may have been updated.
    func refresh(remeasure: Bool = false) async {
        guard !isScanning else { return }
        isScanning = true
        let found = await Self.scan(roots)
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
        let matching = query.isEmpty ? apps : apps.filter {
            $0.name.localizedStandardContains(query) || $0.bundleID?.localizedStandardContains(query) == true
        }
        switch sort {
        case .name:
            return matching.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size:
            return matching.sorted { (sizes[$0.url] ?? -1) > (sizes[$1.url] ?? -1) }
        }
    }

    var selected: AppInfo? {
        selection.flatMap { id in apps.first { $0.id == id } }
    }

    func size(of app: AppInfo) -> Int64? { sizes[app.url] }

    /// Every listed app's size together, once all are measured.
    var totalSize: Int64? {
        apps.allSatisfy { sizes[$0.url] != nil } ? apps.reduce(0) { $0 + (sizes[$1.url] ?? 0) } : nil
    }

    /// Waits for the sizes being measured, for tests.
    func waitForSizes() async {
        await measuring?.value
    }

    private func measureMissing() {
        let missing = apps.filter { sizes[$0.url] == nil }.map(\.url)
        guard !missing.isEmpty else { return }
        let previous = measuring
        measuring = Task {
            await previous?.value
            await measure(missing.filter { sizes[$0] == nil })
        }
    }

    /// Measures a few apps at a time off the main thread, handing sizes over in small batches
    /// so the grid redraws a handful of times rather than once per app.
    private func measure(_ urls: [URL]) async {
        await withTaskGroup(of: (URL, Int64).self) { group in
            var queue = urls.makeIterator()
            for _ in 0..<Self.measuredAtOnce {
                guard let url = queue.next() else { break }
                group.addTask { (url, await Self.size(of: url)) }
            }
            var batch: [URL: Int64] = [:]
            for await (url, size) in group {
                batch[url] = size
                if batch.count >= 8 {
                    sizes.merge(batch) { $1 }
                    batch.removeAll()
                }
                if let next = queue.next() {
                    group.addTask { (next, await Self.size(of: next)) }
                }
            }
            sizes.merge(batch) { $1 }
        }
    }

    @concurrent private static func scan(_ roots: [URL]) async -> [AppInfo] {
        AppScanner.scan(roots)
    }

    @concurrent private static func size(of url: URL) async -> Int64 {
        AppScanner.size(of: url)
    }
}
