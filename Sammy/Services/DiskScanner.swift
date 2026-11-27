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

    @concurrent static func scan(_ url: URL, smallestKept: Int64 = smallestKept, isCancelled: @escaping @Sendable () -> Bool = { false }) async -> DiskItem {
        let volume = try? url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        return walk(url, volume: volume, smallestKept: smallestKept, isCancelled: isCancelled)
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

    private static func walk(_ folder: URL, volume: NSObject?, smallestKept: Int64, isCancelled: @Sendable () -> Bool) -> DiskItem {
        var item = DiskItem(url: folder, size: 0, isFolder: true, modified: try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        guard let entries = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: []) else {
            item.unreadable = 1
            return item
        }
        for entry in entries {
            if isCancelled() { break }
            guard let values = try? entry.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else { continue }
            if values.isDirectory == true {
                // Another volume mounted inside, like a disk image, isn't part of this disk.
                if let volume, let other = values.volumeIdentifier as? NSObject, !other.isEqual(volume) { continue }
                let child = walk(entry, volume: volume, smallestKept: smallestKept, isCancelled: isCancelled)
                item.size += child.size
                item.unreadable += child.unreadable
                item.children.append(child)
            } else {
                let size = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
                item.size += size
                if size < smallestKept {
                    item.smallerSize += size
                    item.smallerCount += 1
                } else {
                    item.children.append(DiskItem(url: entry, size: size, isFolder: false, modified: values.contentModificationDate))
                }
            }
        }
        item.children.sort { $0.size > $1.size }
        return item
    }
}
