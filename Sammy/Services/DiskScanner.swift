import Foundation

/// One folder or file in the disk map, with the space it takes on disk.
nonisolated struct DiskItem: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    /// Bytes allocated on disk, which is what removing it frees.
    var size: Int64
    var isFolder: Bool
    var modified: Date?
    /// Biggest first. Files under the scan's smallest size are summed into `smallerSize`.
    var children: [DiskItem] = []
    /// What the folder's small files take together, and how many there are.
    var smallerSize: Int64 = 0
    var smallerCount = 0
    /// Folders inside that couldn't be read, so the size may be short.
    var unreadable = 0

    var name: String { url.lastPathComponent }
}

/// Walks a folder for the disk map (G1). It stays on the folder's own volume, never follows
/// symlinks, and only reads sizes and dates: nothing is opened or changed.
nonisolated enum DiskScanner {
    /// Files smaller than this are summed per folder instead of kept one by one.
    static let smallestKept: Int64 = 1 << 20

    /// Maps `url`. The top two levels of folders are read in parallel, so a whole disk doesn't
    /// wait on one folder at a time. Folders in `skipped` (by path) aren't entered.
    @concurrent static func scan(
        _ url: URL,
        smallestKept: Int64 = smallestKept,
        skipped: Set<String> = [],
        progress: WalkProgress? = nil,
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) async -> DiskItem {
        let volume = try? url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let walk = Walk(volume: volume.map(VolumeBox.init), smallestKept: smallestKept, skipped: skipped, progress: progress, isCancelled: isCancelled)
        return await walk.parallel(url, depth: 0)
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

    private static let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentModificationDateKey, .volumeIdentifierKey]

    /// A volume identifier, which Foundation gives as an untyped object.
    private struct VolumeBox: @unchecked Sendable {
        let value: NSObject
    }

    /// One scan's settings, shared by its parallel parts.
    private struct Walk: Sendable {
        let volume: VolumeBox?
        let smallestKept: Int64
        let skipped: Set<String>
        let progress: WalkProgress?
        let isCancelled: @Sendable () -> Bool

        /// Reads a folder, then its folders, in parallel down to the second level.
        func parallel(_ folder: URL, depth: Int) async -> DiskItem {
            guard depth < 2 else { return walk(folder) }
            var (item, folders) = read(folder)
            let children = await withTaskGroup(of: DiskItem.self) { group in
                for child in folders {
                    group.addTask { await parallel(child, depth: depth + 1) }
                }
                return await group.reduce(into: []) { $0.append($1) }
            }
            for child in children { item.adding(child) }
            item.children.sort { $0.size > $1.size }
            return item
        }

        /// Reads a folder and everything in it, one folder at a time.
        func walk(_ folder: URL) -> DiskItem {
            var (item, folders) = read(folder)
            for child in folders {
                if isCancelled() { break }
                item.adding(walk(child))
            }
            item.children.sort { $0.size > $1.size }
            return item
        }

        /// One folder's files, and the folders in it still to read. Symlinks, other volumes
        /// mounted inside (like a disk image), and skipped folders are left out.
        func read(_ folder: URL) -> (item: DiskItem, folders: [URL]) {
            var item = DiskItem(url: folder, size: 0, isFolder: true, modified: try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            guard !isCancelled(), let entries = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: []) else {
                item.unreadable = 1
                progress?.add(WalkProgress.Tally(folders: 1, unreadable: 1))
                return (item, [])
            }
            var folders: [URL] = []
            var files = 0
            for entry in entries {
                guard let values = try? entry.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else { continue }
                if values.isDirectory == true {
                    if let volume, let other = values.volumeIdentifier as? NSObject, !other.isEqual(volume.value) { continue }
                    if skipped.contains(entry.path) { continue }
                    folders.append(entry)
                } else {
                    let size = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
                    files += 1
                    item.size += size
                    if size < smallestKept {
                        item.smallerSize += size
                        item.smallerCount += 1
                    } else {
                        item.children.append(DiskItem(url: entry, size: size, isFolder: false, modified: values.contentModificationDate))
                    }
                }
            }
            progress?.add(WalkProgress.Tally(folders: 1, files: files, bytes: item.size))
            return (item, folders)
        }
    }
}

nonisolated private extension DiskItem {
    /// Adds a folder read on its own, with its size and unreadable count.
    mutating func adding(_ child: DiskItem) {
        size += child.size
        unreadable += child.unreadable
        children.append(child)
    }
}
