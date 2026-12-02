import Foundation
import Observation

/// Large & Old Files: the biggest files in the home folder or on the whole disk, by kind.
/// Nothing starts ticked: these are the user's own files.
@Observable
final class LargeFilesModel {
    var scope = LargeFiles.Scope.home
    /// Lists only files not opened or changed for the age in Settings.
    var showsOnlyOld = false
    private(set) var files: [LargeFile] = []
    private(set) var isFinding = false
    private(set) var hasFound = false
    /// The last walk was stopped before it finished, so the list may be short.
    private(set) var wasStopped = false
    /// How far the walk has got, read a few times a second.
    private(set) var tally = WalkProgress.Tally()
    var chosen: Set<URL> = []

    let apps: AppsModel
    @ObservationIgnored private let home: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var flag: StopFlag?

    init(apps: AppsModel, home: URL = FileManager.default.homeDirectoryForCurrentUser, defaults: UserDefaults = .standard) {
        self.apps = apps
        self.home = home
        self.defaults = defaults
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

    /// Walks again from the start, stopping a walk already going.
    func find() {
        flag?.set()
        task?.cancel()
        let flag = StopFlag()
        self.flag = flag
        let progress = WalkProgress()
        isFinding = true
        wasStopped = false
        tally = WalkProgress.Tally()
        let (scope, smallest, readsProtected) = (scope, smallest, apps.hasFullDiskAccess)
        task = Task {
            let watch = Task {
                while !Task.isCancelled {
                    tally = progress.tally
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            let found = await LargeFiles.find(scope, home: home, readsProtected: readsProtected, smallest: smallest, progress: progress, stop: flag)
            watch.cancel()
            // A newer walk took over.
            guard self.flag === flag else { return }
            tally = progress.tally
            files = found.filter { !apps.isHiddenInDryRun($0.url) }
            chosen.formIntersection(files.map(\.url))
            wasStopped = flag.isSet
            isFinding = false
            hasFound = true
            self.flag = nil
        }
    }

    /// Stops the walk and lists what it found so far.
    func stop() {
        flag?.set()
    }

    func waitForFinding() async {
        await task?.value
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
        files.removeAll { gone.contains($0.url) }
        chosen.subtract(gone)
    }
}
