import CoreServices
import Foundation

/// Tells Sammy what arrived or changed in some folders. It reports the item right inside a
/// watched folder (the app, the download, the plist), once the folders have been quiet for a
/// moment, so an app being copied in reads as one item.
protocol FolderWatching: AnyObject {
    func start(_ folders: [URL], onChange: @escaping @MainActor (Set<URL>) -> Void)
    func stop()
}

/// Watches with FSEvents, file by file, which costs nothing while nothing changes.
final class FolderWatcher: FolderWatching {
    private var stream: FSEventStreamRef?
    private var onChange: (@MainActor (Set<URL>) -> Void)?
    private var settling: Task<Void, Never>?
    private var changed: Set<URL> = []
    private var roots: [(spellings: [String], folder: URL)] = []
    private let quietPeriod: Duration

    init(quietPeriod: Duration = .seconds(2)) {
        self.quietPeriod = quietPeriod
    }

    func start(_ folders: [URL], onChange: @escaping @MainActor (Set<URL>) -> Void) {
        stop()
        self.onChange = onChange
        roots = folders.map { folder in
            // FSEvents may spell a path as written, resolved (/private/var), or on the data volume.
            let resolved = VolumeWalker.realPath(folder.path)
            let spellings = [folder.path, resolved, VolumeWalker.startupData.path + resolved]
            return (Array(Set(spellings)), folder)
        }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            // The stream runs on the main queue.
            MainActor.assumeIsolated {
                Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue().saw(list.prefix(count))
            }
        }
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, folders.map(\.path) as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, FSEventStreamCreateFlags(flags)
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    func stop() {
        settling?.cancel()
        changed = []
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func saw(_ paths: some Sequence<String>) {
        for path in paths {
            if let item = Self.item(at: path, in: roots) { changed.insert(item) }
        }
        guard !changed.isEmpty else { return }
        settling?.cancel()
        settling = Task { [weak self, quietPeriod] in
            try? await Task.sleep(for: quietPeriod)
            guard !Task.isCancelled, let self else { return }
            let items = changed
            changed = []
            onChange?(items)
        }
    }

    /// The item right inside a watched folder that `path` is or is in, spelled as the folder
    /// was given. Nil for the folder itself or a path outside them.
    nonisolated static func item(at path: String, in roots: [(spellings: [String], folder: URL)]) -> URL? {
        for root in roots {
            for spelling in root.spellings where path.hasPrefix(spelling + "/") {
                let rest = path.dropFirst(spelling.count + 1)
                guard let first = rest.split(separator: "/").first else { continue }
                return root.folder.appendingPathComponent(String(first))
            }
        }
        return nil
    }
}
