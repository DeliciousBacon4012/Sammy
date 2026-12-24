import Darwin
import Foundation
import Synchronization

/// One file a walk found.
nonisolated struct WalkedFile: Hashable, Sendable {
    let url: URL
    /// Bytes allocated on disk: what moving it to the Trash frees.
    let size: Int64
    /// Bytes of content. More than `size` for compressed files, and for files kept only in iCloud,
    /// which take no space here.
    let length: Int64
    let modified: Date?

    /// Kept only in iCloud: reading it would download it.
    var isOnlyInCloud: Bool { size == 0 && length > 0 }
}

/// How far a walk has got. The walk adds to it from several threads; the page reads it.
nonisolated final class WalkProgress: Sendable {
    struct Tally: Equatable, Sendable {
        var folders = 0
        var files = 0
        var bytes: Int64 = 0
        /// Folders that couldn't be listed, usually for lack of Full Disk Access.
        var unreadable = 0
    }

    private let state = Mutex(Tally())

    var tally: Tally { state.withLock { $0 } }

    func add(_ change: Tally) {
        state.withLock {
            $0.folders += change.folders
            $0.files += change.files
            $0.bytes += change.bytes
            $0.unreadable += change.unreadable
        }
    }
}

/// Walks folders fast for the whole-disk tools: several folders are listed at once, each walk
/// stays on its starting volume, symlinks are never followed, only regular files are reported,
/// and only sizes and dates are read. Nothing is opened or changed.
nonisolated enum VolumeWalker {
    struct Options: Sendable {
        /// Folders not entered, by path.
        var skipped: Set<String> = []
        /// Whether to look inside apps, libraries, and other bundles, or pass them by.
        var entersPackages = true
        /// Whether to pass by files and folders whose names start with a dot or that are hidden.
        var skipsHidden = false
        /// Files smaller than this are counted but not reported.
        var smallest: Int64 = 0
    }

    /// The startup disk's data volume, where everything that isn't macOS itself lives. Walking it
    /// instead of / counts each file once: /Users and the rest are firmlinks into it.
    static let startupData = URL(fileURLWithPath: "/System/Volumes/Data", isDirectory: true)

    /// Walks `roots` with `width` folders listed at once, reporting files at least `options.smallest`
    /// to `found` in batches, from any thread. Returns when every folder is done or `stop` is set.
    @concurrent static func walk(
        _ roots: [URL],
        options: Options = Options(),
        width: Int = 8,
        progress: WalkProgress = WalkProgress(),
        stop: StopFlag = StopFlag(),
        found: @escaping @Sendable ([WalkedFile]) -> Void
    ) async {
        // Paths are compared as written out in full, so /var and /private/var match.
        let options = {
            var resolved = options
            resolved.skipped = Set(options.skipped.map(realPath))
            return resolved
        }()
        let queue = FolderQueue(roots.map { realPath($0.path) }.compactMap { root in
            FolderListing.volume(of: root).map { Folder(path: root, volume: $0) }
        })
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<max(width, 1) {
                group.addTask {
                    while let folder = await queue.next(unless: stop) {
                        let listed = list(folder, options: options)
                        queue.finish(adding: listed.folders)
                        progress.add(listed.tally)
                        if !listed.files.isEmpty { found(listed.files) }
                    }
                }
            }
        }
    }

    /// The path a person would know a file by: a path in the startup disk's data volume becomes
    /// its firmlink, so /System/Volumes/Data/Users/… reads /Users/….
    static func shownURL(_ url: URL, firmlinks: [String: String] = firmlinks) -> URL {
        let prefix = startupData.path + "/"
        guard url.path.hasPrefix(prefix) else { return url }
        let inside = String(url.path.dropFirst(prefix.count))
        let match = firmlinks.keys
            .filter { inside == $0 || inside.hasPrefix($0 + "/") }
            .max { $0.count < $1.count }
        guard let match, let shown = firmlinks[match] else { return url }
        return URL(fileURLWithPath: shown + inside.dropFirst(match.count))
    }

    /// The data volume's firmlinks from /usr/share/firmlinks, by their path inside the volume.
    static let firmlinks: [String: String] = parseFirmlinks((try? String(contentsOfFile: "/usr/share/firmlinks", encoding: .utf8)) ?? "")

    /// Each line is the path at the root, a tab, and the path inside the data volume.
    static func parseFirmlinks(_ text: String) -> [String: String] {
        var links: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            guard parts.count == 2, parts[0].hasPrefix("/") else { continue }
            links[String(parts[1])] = String(parts[0])
        }
        return links
    }

    /// The path with every symlink followed, the way listings spell it: /var becomes /private/var.
    /// (`resolvingSymlinksInPath` does the opposite.) A path that doesn't exist stays as it is.
    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    // MARK: Listing one folder

    private static func list(_ folder: Folder, options: Options) -> (folders: [Folder], files: [WalkedFile], tally: WalkProgress.Tally) {
        var tally = WalkProgress.Tally(folders: 1)
        guard let listed = FolderListing.read(folder.path, on: folder.volume) else {
            tally.unreadable = 1
            return ([], [], tally)
        }
        // Another volume mounted inside, like a disk image, isn't part of this walk.
        guard !listed.isElsewhere else { return ([], [], WalkProgress.Tally()) }
        var folders: [Folder] = []
        var files: [WalkedFile] = []
        for entry in listed.entries {
            if options.skipsHidden, entry.isHidden { continue }
            let path = FolderListing.path(entry.name, in: folder.path)
            switch entry.kind {
            case .folder:
                guard !options.skipped.contains(path), !entry.isInCloudOnly else { continue }
                if !options.entersPackages, isPackage(path, named: entry.name) { continue }
                folders.append(Folder(path: path, volume: folder.volume))
            case .file:
                tally.files += 1
                tally.bytes += entry.size
                guard max(entry.size, entry.length) >= options.smallest else { continue }
                files.append(WalkedFile(url: URL(fileURLWithPath: path, isDirectory: false), size: entry.size, length: entry.length, modified: entry.modified))
            case .link, .other:
                // Named pipes, sockets, and devices aren't files: opening a pipe waits for a
                // writer, and reading one takes data meant for another app.
                continue
            }
        }
        return (folders, files, tally)
    }

    /// Whether macOS shows a folder as one file, like an app. Only a folder with an ending can be.
    private static func isPackage(_ path: String, named name: String) -> Bool {
        guard name.dropFirst().contains(".") else { return false }
        return (try? URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: [.isPackageKey]).isPackage) == true
    }

    fileprivate struct Folder: Sendable {
        let path: String
        let volume: dev_t
    }

    /// Folders waiting to be listed, shared by the walkers. A walker that finds it empty waits
    /// while others are still listing, since they may add more.
    fileprivate final class FolderQueue: Sendable {
        private struct State {
            var waiting: [Folder]
            var listing = 0
        }

        private let state: Mutex<State>

        init(_ folders: [Folder]) {
            state = Mutex(State(waiting: folders))
        }

        /// The next folder, or nil once nothing is waiting and nothing is being listed, or once
        /// the walk is stopped.
        func next(unless stop: StopFlag) async -> Folder? {
            while !stop.isSet {
                let (folder, isDone) = state.withLock { state -> (Folder?, Bool) in
                    if let folder = state.waiting.popLast() {
                        state.listing += 1
                        return (folder, false)
                    }
                    return (nil, state.listing == 0)
                }
                if let folder { return folder }
                if isDone { return nil }
                try? await Task.sleep(for: .milliseconds(2))
            }
            return nil
        }

        func finish(adding folders: [Folder]) {
            state.withLock {
                $0.waiting += folders
                $0.listing -= 1
            }
        }
    }
}
