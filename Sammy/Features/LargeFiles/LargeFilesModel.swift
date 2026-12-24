import Foundation
import Observation

/// Large & Old Files: the biggest files in the home folder or on the whole disk, by kind.
/// Nothing starts ticked: these are the user's own files.
@Observable
final class LargeFilesModel {
    /// What a walk of one scope found. Kept between launches, and until a newer walk is done.
    nonisolated struct Found: Codable, Sendable {
        let scope: LargeFiles.Scope
        var files: [LargeFile]
        var date = Date.now
        /// The smallest size it listed.
        var smallest: Int64
        /// The walk was stopped before it finished, so the list may be short.
        let wasStopped: Bool
    }

    /// A walk going on.
    private struct Run {
        let flag: StopFlag
        var tally = WalkProgress.Tally()
        var task: Task<Void, Never>?
    }

    var scope = LargeFiles.Scope.home
    /// Lists only files not opened or changed for the age in Settings.
    var showsOnlyOld = false
    private var results: [LargeFiles.Scope: Found] = [:]
    private var runs: [LargeFiles.Scope: Run] = [:]
    private var ticked: [LargeFiles.Scope: Set<URL>] = [:]

    /// What the scope shown has.
    var found: Found? { results[scope] }
    var files: [LargeFile] { found?.files ?? [] }
    var hasFound: Bool { found != nil }
    var wasStopped: Bool { found?.wasStopped ?? false }
    /// The scope shown is being walked. The other one may be too.
    var isFinding: Bool { runs[scope] != nil }
    /// How far its walk has got, read a few times a second.
    var tally: WalkProgress.Tally { runs[scope]?.tally ?? lastTally }
    private var lastTally = WalkProgress.Tally()
    var chosen: Set<URL> {
        get { ticked[scope] ?? [] }
        set { ticked[scope] = newValue }
    }

    let apps: AppsModel
    @ObservationIgnored private let home: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let saver: ListSaver<Found>
    @ObservationIgnored private var hasLoaded = false

    init(apps: AppsModel, home: URL = FileManager.default.homeDirectoryForCurrentUser, defaults: UserDefaults = .standard, saved: SavedList<Found> = SavedList(url: nil)) {
        self.apps = apps
        self.home = home
        self.defaults = defaults
        saver = ListSaver(saved)
    }

    /// Brings back what the last launch found, then looks for the first time if there's nothing
    /// to show.
    func load() async {
        await loadSaved()
        findIfNeeded()
    }

    /// Any call after the first changes nothing.
    private func loadSaved() async {
        let saved = await Self.stillThere(saver.list)
        guard !hasLoaded else { return }
        hasLoaded = true
        for found in saved where results[found.scope] == nil { results[found.scope] = found }
    }

    /// The saved lists, without files that are gone.
    @concurrent
    private static func stillThere(_ saved: SavedList<Found>) async -> [Found] {
        await saved.load().map { found in
            var found = found
            found.files.removeAll { !FileManager.default.fileExists(atPath: $0.url.path) }
            return found
        }
    }

    /// Walks the scope shown only if it hasn't been, or if Settings now asks for smaller files
    /// than it listed. For bigger ones, the small ones leave the list.
    func findIfNeeded() {
        if let found, found.smallest <= smallest {
            guard found.smallest < smallest else { return }
            results[scope]?.files.removeAll { $0.size < smallest }
            results[scope]?.smallest = smallest
        } else if !isFinding {
            find()
        }
    }

    /// Files at least this big are listed (Settings › Clean Up).
    var smallest: Int64 {
        let value = Int64(defaults.integer(forKey: AppPreference.largeFileSize))
        return value > 0 ? value : LargeFiles.defaultSmallest
    }

    /// Files not opened or changed since this are old (Settings › Clean Up).
    var oldCutoff: Date {
        let days = defaults.integer(forKey: AppPreference.oldFileAge)
        return Calendar.current.date(byAdding: .day, value: -(days > 0 ? days : LargeFiles.defaultAge), to: .now) ?? .distantPast
    }

    /// Walks the scope shown from the start, stopping a walk of it already going. The last list
    /// stays until the new one is done.
    func find() {
        let scope = scope
        runs[scope]?.flag.set()
        let flag = StopFlag()
        let progress = WalkProgress()
        runs[scope] = Run(flag: flag)
        let (smallest, readsProtected) = (smallest, apps.hasFullDiskAccess)
        runs[scope]?.task = Task {
            let watch = Task {
                while !Task.isCancelled {
                    if runs[scope]?.flag === flag { runs[scope]?.tally = progress.tally }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            let files = await LargeFiles.find(scope, home: home, readsProtected: readsProtected, smallest: smallest, progress: progress, stop: flag)
            watch.cancel()
            await loadSaved()
            // A newer walk took over.
            guard runs[scope]?.flag === flag else { return }
            runs[scope] = nil
            lastTally = progress.tally
            // A whole list from before is worth more than part of a new one.
            guard !flag.isSet || results[scope] == nil else { return }
            let shown = files.filter { !apps.isHiddenInDryRun($0.url) }
            results[scope] = Found(scope: scope, files: shown, smallest: smallest, wasStopped: flag.isSet)
            ticked[scope]?.formIntersection(shown.map(\.url))
            save()
        }
    }

    /// Stops the walk. With no earlier list, what it found so far is listed.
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

    /// The files shown, by kind.
    var sections: [(kind: LargeFile.Kind, files: [LargeFile])] {
        let cutoff = oldCutoff
        let shown = showsOnlyOld ? files.filter { $0.isOld(before: cutoff) } : files
        return LargeFile.Kind.allCases.compactMap { kind in
            let files = shown.filter { $0.kind == kind }
            return files.isEmpty ? nil : (kind, files)
        }
    }

    var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }

    var chosenSize: Int64 {
        files.filter { chosen.contains($0.url) }.reduce(0) { $0 + $1.size }
    }

    /// Moves the ticked files to the Trash as one removal for Put Back, then takes them off the list.
    func remove() async {
        let ticked = files.filter { chosen.contains($0.url) }
        guard !ticked.isEmpty else { return }
        await apps.moveToTrash(
            ticked.map(\.leftover),
            label: String(localized: "Large & Old Files"),
            prompt: String(localized: "Sammy wants to move files to the Trash.")
        )
        let gone = Set(ticked.map(\.url).filter { !FileManager.default.fileExists(atPath: $0.path) || apps.isHiddenInDryRun($0) })
        for scope in Array(results.keys) { results[scope]?.files.removeAll { gone.contains($0.url) } }
        chosen.subtract(gone)
        save()
    }
}
