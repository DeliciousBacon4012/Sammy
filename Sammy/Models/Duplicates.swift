import CryptoKit
import Darwin
import Foundation
import Synchronization

/// One copy of a file that has others with the same bytes.
nonisolated struct DuplicateFile: Identifiable, Hashable, Sendable, Codable {
    let url: URL
    /// The path a person knows it by.
    let shown: URL
    let modified: Date?
    /// Bytes only this copy holds. A clone shares its bytes with another, so moving it frees
    /// little or nothing.
    let freed: Int64

    var id: URL { url }
}

/// Copies with the same bytes, found by size, then a hash of their first and last bytes, then a
/// hash of the whole file.
nonisolated struct DuplicateGroup: Identifiable, Hashable, Sendable, Codable {
    /// The whole file's SHA-256.
    let id: String
    /// Each copy's length in bytes.
    let length: Int64
    var files: [DuplicateFile]

    var name: String { files.first?.url.lastPathComponent ?? "" }
}

/// How far a duplicate search has got. Read from the page while threads add to it.
nonisolated final class DuplicateProgress: Sendable {
    let walk = WalkProgress()
    private let counts = Mutex((compared: 0, toCompare: 0))

    /// Files compared so far, and how many need comparing.
    var compared: (done: Int, of: Int) { counts.withLock { ($0.compared, $0.toCompare) } }

    fileprivate func comparing(_ total: Int) { counts.withLock { $0.toCompare = total } }
    fileprivate func compared(_ count: Int) { counts.withLock { $0.compared += count } }
}

/// Finds files with the same bytes in the home folder or on the whole disk. It reads files to
/// compare them but never changes one.
nonisolated enum Duplicates {
    /// Smaller files aren't compared: there's little to gain and many of them.
    static let smallest: Int64 = 1_000_000
    /// Bytes read from each end for the quick comparison.
    static let sample = 64 * 1024

    /// What to walk: Large & Old Files' plan, without any Library folder. Copies there belong
    /// to apps, which expect them where they are.
    static func plan(_ scope: LargeFiles.Scope, home: URL, readsProtected: Bool) -> (roots: [URL], options: VolumeWalker.Options) {
        var (roots, options) = LargeFiles.plan(scope, home: home, readsProtected: readsProtected, smallest: smallest)
        let data = VolumeWalker.startupData.path
        let libraries = [home.appendingPathComponent("Library").path, "/Library"]
        options.skipped.formUnion(libraries + libraries.map { data + $0 })
        return (roots, options)
    }

    @concurrent static func find(
        _ scope: LargeFiles.Scope,
        home: URL,
        readsProtected: Bool,
        progress: DuplicateProgress,
        stop: StopFlag
    ) async -> [DuplicateGroup] {
        let (roots, options) = plan(scope, home: home, readsProtected: readsProtected)
        let collected = Collected()
        await VolumeWalker.walk(roots, options: options, progress: progress.walk, stop: stop) { batch in
            collected.add(batch.filter { !$0.isOnlyInCloud && $0.length >= smallest })
        }
        guard !stop.isSet else { return [] }
        return await groups(of: collected.files, progress: progress, stop: stop)
    }

    /// Narrows `files` to groups with the same bytes. Hard links to one file count once, and files
    /// in folders Sammy can't change are left out.
    static func groups(of files: [WalkedFile], progress: DuplicateProgress = DuplicateProgress(), stop: StopFlag = StopFlag()) async -> [DuplicateGroup] {
        let movable = files.filter { FileManager.default.isWritableFile(atPath: $0.url.deletingLastPathComponent().path) }
        let sameLength = Dictionary(grouping: movable, by: \.length).values.filter { $0.count > 1 }
        let candidates = sameLength.flatMap { distinctFiles($0) }
        let bySize = Dictionary(grouping: candidates, by: \.length).values.filter { $0.count > 1 }
        progress.comparing(bySize.reduce(0) { $0 + $1.count })

        // Ends first: most files of the same size differ there.
        let quick = await hash(bySize.flatMap(\.self), stop: stop, progress: progress) { quickHash($0) }
        let byQuick = Dictionary(grouping: bySize.flatMap(\.self).filter { quick[$0.url] != nil }) { "\($0.length)-\(quick[$0.url]!)" }
            .values.filter { $0.count > 1 }

        // Then the whole file, for those that still match. Small ones were read whole already.
        let needsFull = byQuick.flatMap(\.self).filter { $0.length > Int64(2 * sample) }
        let full = await hash(needsFull, stop: stop, progress: nil) { fullHash($0) }
        guard !stop.isSet else { return [] }
        let byFull = Dictionary(grouping: byQuick.flatMap(\.self)) { file -> String? in
            file.length > Int64(2 * sample) ? full[file.url] : quick[file.url]
        }
        let firmlinks = VolumeWalker.firmlinks
        return byFull.compactMap { key, files -> DuplicateGroup? in
            guard let key, files.count > 1 else { return nil }
            return DuplicateGroup(id: key, length: files[0].length, files: files.map { file in
                DuplicateFile(url: file.url, shown: VolumeWalker.shownURL(file.url, firmlinks: firmlinks),
                              modified: file.modified, freed: privateSize(file.url.path) ?? file.size)
            })
        }
        .sorted { ($0.length, $0.id) > ($1.length, $1.id) }
    }

    /// One file per inode, so hard links to one file aren't called copies.
    private static func distinctFiles(_ files: [WalkedFile]) -> [WalkedFile] {
        var seen: Set<String> = []
        return files.filter { file in
            var info = stat()
            guard lstat(file.url.path, &info) == 0 else { return false }
            return seen.insert("\(info.st_dev)-\(info.st_ino)").inserted
        }
    }

    /// Hashes files four at a time.
    private static func hash(
        _ files: [WalkedFile],
        stop: StopFlag,
        progress: DuplicateProgress?,
        with hasher: @escaping @Sendable (URL) -> String?
    ) async -> [URL: String] {
        await withTaskGroup(of: [(URL, String)].self) { group in
            let lanes = 4
            for lane in 0..<lanes {
                group.addTask {
                    var found: [(URL, String)] = []
                    for index in stride(from: lane, to: files.count, by: lanes) {
                        guard !stop.isSet else { break }
                        if let hash = hasher(files[index].url) { found.append((files[index].url, hash)) }
                        progress?.compared(1)
                    }
                    return found
                }
            }
            var hashes: [URL: String] = [:]
            for await found in group {
                for (url, hash) in found { hashes[url] = hash }
            }
            return hashes
        }
    }

    /// SHA-256 of the first and last `sample` bytes, or of the whole file if it's no bigger.
    static func quickHash(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            var hasher = SHA256()
            let length = try handle.seekToEnd()
            try handle.seek(toOffset: 0)
            if length <= UInt64(2 * sample) {
                hasher.update(data: try handle.readToEnd() ?? Data())
            } else {
                hasher.update(data: try handle.read(upToCount: sample) ?? Data())
                try handle.seek(toOffset: length - UInt64(sample))
                hasher.update(data: try handle.read(upToCount: sample) ?? Data())
            }
            return hex(hasher.finalize())
        } catch {
            return nil
        }
    }

    /// SHA-256 of the whole file, read a megabyte at a time.
    static func fullHash(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            // nil at the end of the file.
            while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
        } catch {
            return nil
        }
        return hex(hasher.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Bytes on disk only this file holds: 0 for a clone whose blocks are all shared.
    static func privateSize(_ path: String) -> Int64? {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        var buffer = [UInt8](repeating: 0, count: 64)
        guard getattrlist(path, &list, &buffer, buffer.count, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW)) == 0 else { return nil }
        return buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) }
    }

    private final class Collected: Sendable {
        private let state = Mutex<[WalkedFile]>([])
        var files: [WalkedFile] { state.withLock { $0 } }
        func add(_ batch: [WalkedFile]) { state.withLock { $0 += batch } }
    }
}
