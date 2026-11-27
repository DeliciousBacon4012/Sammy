import Foundation
import Observation
import Synchronization

/// The disk map (G1): one walk of a folder, the folders opened inside it, and moving what's
/// picked to the Trash, which takes its size off every folder above it.
@Observable
final class DiskMapModel {
    private(set) var root: DiskItem?
    /// The root, then each folder opened from it. The last one is shown.
    private(set) var path: [URL] = []
    private(set) var isScanning = false
    var errorMessage: String?
    /// What System Data holds, read when the inspector opens.
    private(set) var systemData: SystemData?
    private(set) var isReadingSystemData = false
    /// Whether the System Data inspector is open.
    var showsSystemData = false

    @ObservationIgnored private let trash: any Trashing
    @ObservationIgnored private let commands: any CommandRunning
    @ObservationIgnored private var systemDataTask: Task<Void, Never>?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var flag: StopFlag?

    init(trash: any Trashing = LiveTrash(), commands: any CommandRunning = ProcessRunner()) {
        self.trash = trash
        self.commands = commands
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

    func scan(_ url: URL) {
        stop()
        let flag = StopFlag()
        self.flag = flag
        root = nil
        path = [url]
        isScanning = true
        task = Task {
            let item = await DiskScanner.scan(url, isCancelled: { flag.isSet })
            guard !flag.isSet else { return }
            root = item
            isScanning = false
        }
    }

    func stop() {
        flag?.set()
        flag = nil
        isScanning = false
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
            if root != nil { Self.remove(item.url, size: item.size, from: &root!) }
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
