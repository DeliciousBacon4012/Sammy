import Foundation
import Observation

/// Duplicates: files with the same bytes, in the home folder or on the whole disk. In each group
/// one copy is kept by the rule chosen, and the others start ticked. One copy always stays.
@Observable
final class DuplicatesModel {
    enum KeepRule: String, CaseIterable {
        case oldest, newest, shortestPath

        var title: String {
            switch self {
            case .oldest: String(localized: "Keep the Oldest")
            case .newest: String(localized: "Keep the Newest")
            case .shortestPath: String(localized: "Keep the Shortest Path")
            }
        }
    }

    /// What a search of one scope found. Kept between launches, and until a newer one is done.
    nonisolated struct Found: Codable, Sendable {
        let scope: LargeFiles.Scope
        var groups: [DuplicateGroup]
        var date = Date.now
        /// The search was stopped before it finished, so nothing is listed.
        let wasStopped: Bool
    }

    /// A search going on.
    private struct Run {
        let flag: StopFlag
        var tally = WalkProgress.Tally()
        var compared = (done: 0, of: 0)
        var task: Task<Void, Never>?
    }

    var scope = LargeFiles.Scope.home
    var keepRule = KeepRule.oldest {
        didSet {
            guard keepRule != oldValue else { return }
            for scope in results.keys { tickAllButKept(in: scope) }
        }
    }
    private var results: [LargeFiles.Scope: Found] = [:]
    private var runs: [LargeFiles.Scope: Run] = [:]
    private var ticked: [LargeFiles.Scope: Set<URL>] = [:]

    /// What the scope shown has.
    var found: Found? { results[scope] }
    private(set) var groups: [DuplicateGroup] {
        get { found?.groups ?? [] }
        set { results[scope]?.groups = newValue }
    }
    var hasFound: Bool { found != nil }
    var wasStopped: Bool { found?.wasStopped ?? false }
    /// The scope shown is being searched. The other one may be too.
    var isFinding: Bool { runs[scope] != nil }
    /// How far the walk has got, then how many files are compared.
    var tally: WalkProgress.Tally { runs[scope]?.tally ?? last.tally }
    var compared: (done: Int, of: Int) { runs[scope]?.compared ?? last.compared }
    private var last = (tally: WalkProgress.Tally(), compared: (done: 0, of: 0))
    var chosen: Set<URL> {
        get { ticked[scope] ?? [] }
        set { ticked[scope] = newValue }
    }

    let apps: AppsModel
    /// The home folder searched. Debug commands point it at sample files.
    @ObservationIgnored var home: URL
    @ObservationIgnored private let saver: ListSaver<Found>
    @ObservationIgnored private var hasLoaded = false

    init(apps: AppsModel, home: URL = FileManager.default.homeDirectoryForCurrentUser, saved: SavedList<Found> = SavedList(url: nil)) {
        self.apps = apps
        self.home = home
        saver = ListSaver(saved)
    }

    /// Brings back what the last launch found, then searches for the first time if there's
    /// nothing to show.
    func load() async {
        await loadSaved()
        findIfNeeded()
    }

    /// Any call after the first changes nothing.
    private func loadSaved() async {
        let saved = await Self.stillThere(saver.list)
        guard !hasLoaded else { return }
        hasLoaded = true
        for found in saved where results[found.scope] == nil {
            results[found.scope] = found
            tickAllButKept(in: found.scope)
        }
    }

    /// The saved lists, without copies that are gone or changed.
    @concurrent
    private static func stillThere(_ saved: SavedList<Found>) async -> [Found] {
        await saved.load().map { found in
            var found = found
            found.groups = found.groups.compactMap { group in
                var group = group
                group.files.removeAll { !isUnchanged($0, length: group.length) }
                return group.files.count > 1 ? group : nil
            }
            return found
        }
    }

    /// Searches the scope shown only if it hasn't been.
    func findIfNeeded() {
        if !hasFound, !isFinding { find() }
    }

    /// Searches the scope shown from the start, stopping a search of it already going. The last
    /// list stays until the new one is done.
    func find() {
        let scope = scope
        runs[scope]?.flag.set()
        let flag = StopFlag()
        let progress = DuplicateProgress()
        runs[scope] = Run(flag: flag)
        let readsProtected = apps.hasFullDiskAccess
        runs[scope]?.task = Task {
            let watch = Task {
                while !Task.isCancelled {
                    if runs[scope]?.flag === flag {
                        runs[scope]?.tally = progress.walk.tally
                        runs[scope]?.compared = progress.compared
                    }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            let groups = await Duplicates.find(scope, home: home, readsProtected: readsProtected, progress: progress, stop: flag)
            watch.cancel()
            await loadSaved()
            // A newer search took over.
            guard runs[scope]?.flag === flag else { return }
            runs[scope] = nil
            last = (progress.walk.tally, progress.compared)
            guard !flag.isSet || results[scope] == nil else { return }
            let shown = groups.compactMap { group in
                var group = group
                group.files.removeAll { apps.isHiddenInDryRun($0.url) }
                return group.files.count > 1 ? group : nil
            }
            results[scope] = Found(scope: scope, groups: shown.sorted { freed(by: $0) > freed(by: $1) }, wasStopped: flag.isSet)
            tickAllButKept(in: scope)
            save()
        }
    }

    /// Stops the search. A list from before stays; without one nothing is listed, since the
    /// comparison didn't finish.
    func stop() {
        runs[scope]?.flag.set()
    }

    func waitForFinding() async {
        await runs[scope]?.task?.value
    }

    /// Keeps whole lists for the next launch.
    private func save() {
        saver.save(results.values.filter { !$0.wasStopped })
    }

    func finishSaving() async {
        await saver.finish()
    }

    /// The copy the rule keeps.
    func kept(in group: DuplicateGroup) -> DuplicateFile? {
        switch keepRule {
        case .oldest: group.files.min { ($0.modified ?? .distantFuture) < ($1.modified ?? .distantFuture) }
        case .newest: group.files.max { ($0.modified ?? .distantPast) < ($1.modified ?? .distantPast) }
        case .shortestPath: group.files.min { ($0.shown.path.count, $0.shown.path) < ($1.shown.path.count, $1.shown.path) }
        }
    }

    /// What moving every copy but the kept one frees.
    func freed(by group: DuplicateGroup) -> Int64 {
        let kept = kept(in: group)?.url
        return group.files.filter { $0.url != kept }.reduce(0) { $0 + $1.freed }
    }

    var totalFreed: Int64 { groups.reduce(0) { $0 + freed(by: $1) } }

    var chosenSize: Int64 {
        groups.flatMap(\.files).filter { chosen.contains($0.url) }.reduce(0) { $0 + $1.freed }
    }

    /// Ticks every copy but the kept one in each group.
    private func tickAllButKept(in scope: LargeFiles.Scope) {
        ticked[scope] = Set((results[scope]?.groups ?? []).flatMap { group in
            let kept = kept(in: group)?.url
            return group.files.map(\.url).filter { $0 != kept }
        })
    }

    /// Moves the ticked copies to the Trash as one removal for Put Back. One copy always stays:
    /// in a group with every copy ticked, or whose other copies went away since the search, it's
    /// the kept one or else the first. Copies changed since the search aren't copies anymore, so
    /// they stay too and leave the list.
    func remove() async {
        var moving: [DuplicateFile] = []
        for index in groups.indices {
            let length = groups[index].length
            groups[index].files.removeAll { !Self.isUnchanged($0, length: length) }
            let group = groups[index]
            var ticked = group.files.filter { chosen.contains($0.url) }
            if ticked.count == group.files.count, let kept = kept(in: group) {
                ticked.removeAll { $0.url == kept.url }
            }
            moving += ticked
        }
        groups.removeAll { $0.files.count < 2 }
        chosen.formIntersection(groups.flatMap(\.files).map(\.url))
        guard !moving.isEmpty else { return }
        await apps.moveToTrash(
            moving.map { Leftover(url: $0.url, kind: .file, needsAdmin: false) },
            label: String(localized: "Duplicates"),
            prompt: String(localized: "Sammy wants to move files to the Trash.")
        )
        let gone = Set(moving.map(\.url).filter { !FileManager.default.fileExists(atPath: $0.path) || apps.isHiddenInDryRun($0) })
        groups = groups.compactMap { group in
            var group = group
            group.files.removeAll { gone.contains($0.url) }
            return group.files.count > 1 ? group : nil
        }
        chosen.subtract(gone)
        save()
    }

    /// Whether a copy is still there with the size and date it had when it was compared.
    nonisolated private static func isUnchanged(_ file: DuplicateFile, length: Int64) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.url.path),
              (attributes[.size] as? NSNumber)?.int64Value == length else { return false }
        guard let then = file.modified, let now = attributes[.modificationDate] as? Date else { return true }
        return abs(now.timeIntervalSince(then)) < 1
    }
}
