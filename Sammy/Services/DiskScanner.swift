import Darwin
import Foundation

/// One folder or file in the disk map, with the space it takes on disk.
nonisolated struct DiskItem: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    /// Bytes allocated on disk, which is what removing it frees.
    var size: Int64
    var isFolder: Bool
    var modified: Date?
    /// Biggest first. Files and folders under the scan's smallest size are summed into `smallerSize`.
    var children: [DiskItem] = []
    /// What the folder's small items take together, and how many there are.
    var smallerSize: Int64 = 0
    var smallerCount = 0
    /// Folders inside that couldn't be read, so the size may be short.
    var unreadable = 0

    var name: String { url.lastPathComponent }
}

/// Walks a folder for the disk map (G1). It stays on the folder's own volume, never follows
/// symlinks, and only reads sizes and dates: nothing is opened or changed.
nonisolated enum DiskScanner {
    /// Files and folders smaller than this are summed per folder instead of kept one by one: a
    /// whole disk has hundreds of thousands of them.
    static let smallestKept: Int64 = 1 << 20

    /// Maps `url`. Folders are read side by side down to `parallelDepth`, deep enough that a home
    /// folder on a whole-disk map isn't read one folder at a time. Folders in `skipped` (by path)
    /// aren't entered.
    @concurrent static func scan(
        _ url: URL,
        smallestKept: Int64 = smallestKept,
        skipped: Set<String> = [],
        progress: WalkProgress? = nil,
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) async -> DiskItem {
        let walk = Walk(volume: FolderListing.volume(of: url.path), smallestKept: smallestKept, skipped: skipped, progress: progress, isCancelled: isCancelled)
        let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return await walk.parallel(Found(path: url.path, modified: modified), depth: 0)
            ?? DiskItem(url: url, size: 0, isFolder: true, unreadable: 1)
    }

    private static let parallelDepth = 6

    /// A folder still to read.
    private struct Found {
        let path: String
        let modified: Date?
    }

    /// A folder's whole size without keeping its tree, and how many folders couldn't be read.
    static func totalSize(_ url: URL) -> (size: Int64, unreadable: Int) {
        var unreadable = 0
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey], options: [], errorHandler: { _, _ in
            unreadable += 1
            return true
        }) else { return (0, 1) }
        var size: Int64 = 0
        while let file = enumerator.nextObject() as? URL {
            guard let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]), values.isRegularFile == true else { continue }
            size += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return (size, unreadable)
    }

    /// One scan's settings, shared by its parallel parts.
    private struct Walk: Sendable {
        let volume: dev_t?
        let smallestKept: Int64
        let skipped: Set<String>
        let progress: WalkProgress?
        let isCancelled: @Sendable () -> Bool

        /// Reads a folder, then the folders in it side by side. Nil for another volume mounted
        /// inside, like a disk image.
        func parallel(_ folder: Found, depth: Int) async -> DiskItem? {
            guard depth < DiskScanner.parallelDepth else { return walk(folder, depth: depth) }
            guard let found = read(folder) else { return nil }
            var item = found.item
            await withTaskGroup(of: DiskItem?.self) { group in
                for child in found.folders {
                    group.addTask { await parallel(child, depth: depth + 1) }
                }
                for await child in group {
                    if let child { item.add(child, smallestKept: depth == 0 ? 0 : smallestKept) }
                }
            }
            // The mapped folder itself may be small, so its own items fold only next to its size.
            if depth == 0 { item.foldChildren(under: min(smallestKept, item.size / 1000 + 1)) }
            item.children.sort { $0.size > $1.size }
            return item
        }

        /// Reads a folder and everything in it, one folder at a time.
        func walk(_ folder: Found, depth: Int) -> DiskItem? {
            guard let found = read(folder) else { return nil }
            var item = found.item
            for child in found.folders {
                if isCancelled() { break }
                if let child = walk(child, depth: depth + 1) { item.add(child, smallestKept: smallestKept) }
            }
            item.children.sort { $0.size > $1.size }
            return item
        }

        /// One folder's files, and the folders in it still to read. Links, skipped folders, and
        /// folders kept only in the cloud are left out.
        func read(_ folder: Found) -> (item: DiskItem, folders: [Found])? {
            var item = DiskItem(url: URL(fileURLWithPath: folder.path, isDirectory: true), size: 0, isFolder: true, modified: folder.modified)
            guard !isCancelled(), let listed = FolderListing.read(folder.path, on: volume) else {
                item.unreadable = 1
                progress?.add(WalkProgress.Tally(folders: 1, unreadable: 1))
                return (item, [])
            }
            guard !listed.isElsewhere else { return nil }
            var folders: [Found] = []
            var files = 0
            for entry in listed.entries {
                let path = FolderListing.path(entry.name, in: folder.path)
                switch entry.kind {
                case .folder:
                    if !entry.isInCloudOnly, !skipped.contains(path) { folders.append(Found(path: path, modified: entry.modified)) }
                case .file:
                    files += 1
                    item.size += entry.size
                    if entry.size < smallestKept {
                        item.smallerSize += entry.size
                        item.smallerCount += 1
                    } else {
                        item.children.append(DiskItem(url: URL(fileURLWithPath: path, isDirectory: false), size: entry.size, isFolder: false, modified: entry.modified))
                    }
                case .link, .other:
                    continue
                }
            }
            progress?.add(WalkProgress.Tally(folders: 1, files: files, bytes: item.size))
            return (item, folders)
        }
    }
}

nonisolated private extension DiskItem {
    mutating func foldChildren(under smallest: Int64) {
        let small = children.filter { $0.size < smallest }
        smallerSize += small.reduce(0) { $0 + $1.size }
        smallerCount += small.count
        children.removeAll { $0.size < smallest }
    }

    /// Adds a folder read on its own, or only its size when it's smaller than `smallestKept`.
    mutating func add(_ child: DiskItem, smallestKept: Int64) {
        size += child.size
        unreadable += child.unreadable
        if child.size < smallestKept {
            smallerSize += child.size
            smallerCount += 1
        } else {
            children.append(child)
        }
    }
}

/// A disk map as it's kept between launches: names only, since each path is its folder's.
nonisolated extension DiskItem {
    struct Saved: Codable, Sendable {
        var n: String
        var s: Int64
        /// A folder's children; nil for a file.
        var c: [Saved]?
        var m: Date?
        var ss: Int64?
        var sc: Int?
        var u: Int?
    }

    var saved: Saved {
        Saved(n: name, s: size, c: isFolder ? children.map(\.saved) : nil, m: modified,
              ss: smallerCount == 0 ? nil : smallerSize, sc: smallerCount == 0 ? nil : smallerCount, u: unreadable == 0 ? nil : unreadable)
    }

    init(_ saved: Saved, at url: URL) {
        self.init(url: url, size: saved.s, isFolder: saved.c != nil, modified: saved.m,
                  children: (saved.c ?? []).map { DiskItem($0, at: url.appendingPathComponent($0.n, isDirectory: $0.c != nil)) },
                  smallerSize: saved.ss ?? 0, smallerCount: saved.sc ?? 0, unreadable: saved.u ?? 0)
    }
}
