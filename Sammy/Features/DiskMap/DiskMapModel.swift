import Foundation
import Observation
import Synchronization

/// One place measured: everything in it, and when. Kept between launches.
nonisolated struct DiskMap: Codable, Sendable {
    var root: DiskItem
    var date = Date.now
    /// The folders macOS guards were left out, for lack of Full Disk Access.
    var leftOutGuarded = false
    /// For a whole disk, what the disk itself says it holds.
    var used: Int64?

    /// What the disk holds that the map doesn't show, like macOS's own guarded files.
    var notMeasured: Int64 { max((used ?? 0) - root.size, 0) }

    init(root: DiskItem, leftOutGuarded: Bool, used: Int64? = nil) {
        self.root = root
        self.leftOutGuarded = leftOutGuarded
        self.used = used
    }

    private enum CodingKeys: CodingKey { case place, item, date, leftOutGuarded, used }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(root.url, forKey: .place)
        try container.encode(root.saved, forKey: .item)
        try container.encode(date, forKey: .date)
        try container.encode(leftOutGuarded, forKey: .leftOutGuarded)
        try container.encodeIfPresent(used, forKey: .used)
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        root = DiskItem(try container.decode(DiskItem.Saved.self, forKey: .item), at: try container.decode(URL.self, forKey: .place))
        date = try container.decode(Date.self, forKey: .date)
        leftOutGuarded = try container.decode(Bool.self, forKey: .leftOutGuarded)
        used = try container.decodeIfPresent(Int64.self, forKey: .used)
    }
}

/// The disk map (G1): the places measured, the folders opened inside the one shown, and moving
/// what's picked to the Trash, which takes its size off every folder above it. A map stays until
/// a newer one of the same place is finished.
@Observable
final class DiskMapModel {
    /// The last maps, newest first, one for each place.
    private(set) var maps: [DiskMap] = []
    /// The place shown, then each folder opened from it. The last one is shown.
    private(set) var path: [URL] = []
    /// The place being measured.
    private(set) var measuring: URL?
    var errorMessage: String?
    /// What System Data holds, read when the inspector opens.
    private(set) var systemData: SystemData?
    private(set) var isReadingSystemData = false
    /// Whether the System Data inspector is open.
    var showsSystemData = false
    /// How far the walk has got, read a few times a second.
    private(set) var tally = WalkProgress.Tally()
    /// What the place being measured holds in all, when that's known beforehand.
    private(set) var expected: Int64?

    @ObservationIgnored private let trash: any Trashing
    @ObservationIgnored private let commands: any CommandRunning
    @ObservationIgnored private var systemDataTask: Task<Void, Never>?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var flag: StopFlag?
    @ObservationIgnored private let hasFullDiskAccess: () -> Bool
    @ObservationIgnored private let saver: ListSaver<DiskMap>
    @ObservationIgnored private var hasLoaded = false

    /// The most places kept.
    static let limit = 3

    init(trash: any Trashing = LiveTrash(), commands: any CommandRunning = ProcessRunner(), saved: SavedList<DiskMap> = SavedList(url: nil), hasFullDiskAccess: @escaping () -> Bool = { FullDiskAccess.isGranted }) {
        self.trash = trash
        self.commands = commands
        self.hasFullDiskAccess = hasFullDiskAccess
        saver = ListSaver(saved)
    }

    /// Brings back the maps from the last launch, and shows the newest. Any call after the first
    /// changes nothing.
    func load() async {
        let saved = await Self.stillThere(saver.list)
        guard !hasLoaded else { return }
        hasLoaded = true
        maps += saved.filter { old in !maps.contains { $0.root.url == old.root.url } }
        if path.isEmpty, let newest = maps.first { path = [newest.root.url] }
    }

    @concurrent
    private static func stillThere(_ saved: SavedList<DiskMap>) async -> [DiskMap] {
        await saved.load().filter { FileManager.default.fileExists(atPath: $0.root.url.path) }
    }

    /// The map of the place shown.
    var map: DiskMap? { maps.first { $0.root.url == path.first } }
    var root: DiskItem? { map?.root }
    var leftOutGuarded: Bool { map?.leftOutGuarded ?? false }
    var isScanning: Bool { measuring != nil }
    /// The place shown is the one being measured.
    var isMeasuringShown: Bool { measuring != nil && measuring == path.first }

    /// How much of the place is measured, from 0 to 1, or nil when there's no telling.
    var fraction: Double? {
        guard let expected, expected > 0 else { return nil }
        // Copies that share their space count twice, so it could pass the end before it's there.
        return min(Double(tally.bytes) / Double(expected), 0.99)
    }

    /// Shows a place, measuring it only if it hasn't been.
    func show(_ place: URL) {
        guard maps.contains(where: { $0.root.url == place }) else { return scan(place) }
        path = [place]
    }

    /// The startup disk's name, like "Macintosh HD".
    static let diskName = (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName) ?? String(localized: "Startup Disk")

    /// What a folder in the path is called: the disk's name for the whole disk.
    func title(of url: URL) -> String {
        url == VolumeWalker.startupData ? Self.diskName : url.lastPathComponent
    }

    /// Maps the whole startup disk: its data volume, where everything but macOS itself lives,
    /// so each file counts once.
    func mapWholeDisk() {
        show(VolumeWalker.startupData)
    }

    /// Reads System Data's parts again. Only reads.
    func readSystemData() {
        guard !isReadingSystemData else { return }
        isReadingSystemData = true
        systemDataTask = Task {
            systemData = await SystemDataReader.read(commands: commands)
            isReadingSystemData = false
        }
    }

    func waitForSystemData() async {
        await systemDataTask?.value
    }

    /// The folder being shown.
    var current: DiskItem? {
        guard var item = root else { return nil }
        for url in path.dropFirst() {
            guard let child = item.children.first(where: { $0.url == url }) else { break }
            item = child
        }
        return item
    }

    /// Measures a place again. Its last map stays until the new one is done.
    func scan(_ url: URL) {
        flag?.set()
        let flag = StopFlag()
        self.flag = flag
        let progress = WalkProgress()
        if path.first != url { path = [url] }
        tally = WalkProgress.Tally()
        measuring = url
        // The disk says what it holds; for a folder, the last map is a good guess.
        let used = url == VolumeWalker.startupData ? FolderListing.spaceUsed(by: url.path) : nil
        expected = used ?? maps.first { $0.root.url == url }?.root.size
        let skipped = Self.skipped(for: url, readsGuarded: hasFullDiskAccess())
        task = Task {
            let watch = Task {
                while !Task.isCancelled {
                    tally = progress.tally
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            let item = await DiskScanner.scan(url, skipped: skipped.all, progress: progress, isCancelled: { flag.isSet })
            watch.cancel()
            await load()
            guard !flag.isSet else { return }
            tally = progress.tally
            maps.removeAll { $0.root.url == url }
            maps.insert(DiskMap(root: item, leftOutGuarded: skipped.guarded.contains { $0.hasPrefix(url.path + "/") }, used: used), at: 0)
            maps = Array(maps.prefix(Self.limit))
            measuring = nil
            keepPathOnTheMap()
            saver.save(maps)
        }
    }

    /// Stays in the folder being looked at, or the nearest one above it that's still there.
    private func keepPathOnTheMap() {
        guard var item = root else {
            path = maps.first.map { [$0.root.url] } ?? []
            return
        }
        var found = [item.url]
        for url in path.dropFirst() {
            guard let child = item.children.first(where: { $0.url == url }) else { break }
            item = child
            found.append(url)
        }
        path = found
    }

    /// Folders not entered: mount points of other volumes on the whole disk, and without Full
    /// Disk Access the ones macOS guards, which it would stop to ask about.
    static func skipped(for url: URL, readsGuarded: Bool, home: URL = .homeDirectory) -> (all: Set<String>, guarded: Set<String>) {
        let data = VolumeWalker.startupData.path
        var all: Set<String> = url == VolumeWalker.startupData ? Set(["Volumes", "home", "mnt"].map { data + "/" + $0 }) : []
        guard !readsGuarded else { return (all, []) }
        let folders = FullDiskAccess.guardedFolders(home: home).map(\.path)
        let guarded = Set(folders + folders.map { data + $0 })
        all.formUnion(guarded)
        return (all, guarded)
    }

    func stop() {
        flag?.set()
        flag = nil
        measuring = nil
        keepPathOnTheMap()
    }

    /// Returns once the maps are on disk.
    func finishSaving() async {
        await saver.finish()
    }

    func waitUntilDone() async {
        await task?.value
    }

    func open(_ child: DiskItem) {
        guard child.isFolder, current?.children.contains(child) == true else { return }
        path.append(child.url)
    }

    /// Back to a folder in the path, like a breadcrumb.
    func go(to url: URL) {
        guard let index = path.firstIndex(of: url) else { return }
        path = Array(path[...index])
    }

    func goUp() {
        if path.count > 1 { path.removeLast() }
    }

    func moveToTrash(_ item: DiskItem) {
        guard item.url != root?.url else { return }
        do {
            _ = try trash.trash(item.url)
            if let index = maps.firstIndex(where: { $0.root.url == path.first }) {
                Self.remove(item.url, size: item.size, from: &maps[index].root)
                saver.save(maps)
            }
            path.removeAll { $0 == item.url || $0.path.hasPrefix(item.url.path + "/") }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    private static func remove(_ target: URL, size: Int64, from item: inout DiskItem) -> Bool {
        if let index = item.children.firstIndex(where: { $0.url == target }) {
            item.children.remove(at: index)
            item.size -= size
            return true
        }
        for index in item.children.indices where item.children[index].isFolder && target.path.hasPrefix(item.children[index].url.path + "/") {
            if remove(target, size: size, from: &item.children[index]) {
                item.size -= size
                return true
            }
        }
        return false
    }
}

/// Tells a walk running off the main thread to stop.
nonisolated final class StopFlag: Sendable {
    private let value = Atomic(false)
    var isSet: Bool { value.load(ordering: .relaxed) }
    func set() { value.store(true, ordering: .relaxed) }
}
