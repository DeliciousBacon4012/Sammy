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

    var scope = LargeFiles.Scope.home
    var keepRule = KeepRule.oldest {
        didSet { if keepRule != oldValue { tickAllButKept() } }
    }
    private(set) var groups: [DuplicateGroup] = []
    private(set) var isFinding = false
    private(set) var hasFound = false
    private(set) var wasStopped = false
    /// How far the walk has got, then how many files are compared.
    private(set) var tally = WalkProgress.Tally()
    private(set) var compared = (done: 0, of: 0)
    var chosen: Set<URL> = []

    let apps: AppsModel
    /// The home folder searched. Debug commands point it at sample files.
    @ObservationIgnored var home: URL
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var flag: StopFlag?

    init(apps: AppsModel, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.apps = apps
        self.home = home
    }

    /// Searches again from the start, stopping a search already going.
    func find() {
        flag?.set()
        task?.cancel()
        let flag = StopFlag()
        self.flag = flag
        let progress = DuplicateProgress()
        isFinding = true
        wasStopped = false
        tally = WalkProgress.Tally()
        compared = (0, 0)
        let (scope, readsProtected) = (scope, apps.hasFullDiskAccess)
        task = Task {
            let watch = Task {
                while !Task.isCancelled {
                    tally = progress.walk.tally
                    compared = progress.compared
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            let found = await Duplicates.find(scope, home: home, readsProtected: readsProtected, progress: progress, stop: flag)
            watch.cancel()
            guard self.flag === flag else { return }
            tally = progress.walk.tally
            compared = progress.compared
            groups = found.compactMap { group in
                var group = group
                group.files.removeAll { apps.isHiddenInDryRun($0.url) }
                return group.files.count > 1 ? group : nil
            }
            sortGroups()
            tickAllButKept()
            wasStopped = flag.isSet
            isFinding = false
            hasFound = true
            self.flag = nil
        }
    }

    /// Stops the search. Nothing is listed, since the comparison didn't finish.
    func stop() {
        flag?.set()
    }

    func waitForFinding() async {
        await task?.value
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
    func tickAllButKept() {
        chosen = Set(groups.flatMap { group in
            let kept = kept(in: group)?.url
            return group.files.map(\.url).filter { $0 != kept }
        })
    }

    /// Moves the ticked copies to the Trash as one removal for Put Back. In a group with every
    /// copy ticked, the kept one stays.
    func remove() async {
        var moving: [DuplicateFile] = []
        for group in groups {
            var ticked = group.files.filter { chosen.contains($0.url) }
            if ticked.count == group.files.count, let kept = kept(in: group) {
                ticked.removeAll { $0.url == kept.url }
            }
            moving += ticked
        }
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
    }

    private func sortGroups() {
        groups.sort { freed(by: $0) > freed(by: $1) }
    }
}
