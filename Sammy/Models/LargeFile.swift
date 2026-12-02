import CoreServices
import Foundation
import Synchronization
import UniformTypeIdentifiers

/// A big file a walk found, for Large & Old Files.
nonisolated struct LargeFile: Identifiable, Hashable, Sendable {
    nonisolated enum Kind: Int, CaseIterable, Identifiable, Sendable {
        case videos, diskImages, archives, documents, audio, pictures, other

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .videos: String(localized: "Videos")
            case .diskImages: String(localized: "Disk Images")
            case .archives: String(localized: "Archives")
            case .documents: String(localized: "Documents")
            case .audio: String(localized: "Music and Audio")
            case .pictures: String(localized: "Pictures")
            case .other: String(localized: "Other Files")
            }
        }
    }

    /// Where it is, which is what's moved.
    let url: URL
    /// The path a person knows it by (/Users/…, not /System/Volumes/Data/Users/…).
    let shown: URL
    /// Bytes on disk: what moving it to the Trash frees.
    let size: Int64
    let kind: Kind
    let modified: Date?
    /// When it was last opened, from Spotlight.
    var lastOpened: Date?

    var id: URL { url }

    /// The later of when it was opened and changed.
    var lastUsed: Date? {
        [lastOpened, modified].compactMap(\.self).max()
    }

    /// Not opened or changed since `cutoff`.
    func isOld(before cutoff: Date) -> Bool {
        lastUsed.map { $0 < cutoff } ?? false
    }

    var leftover: Leftover {
        Leftover(url: url, kind: .file, needsAdmin: false)
    }
}

/// Finds the biggest files in the home folder or on the whole startup disk, with `VolumeWalker`.
/// It reads sizes, dates, and Spotlight's last-opened date; nothing is opened or changed.
nonisolated enum LargeFiles {
    enum Scope: String, CaseIterable, Sendable {
        case home, wholeDisk
    }

    /// Choices for Settings › Clean Up, in bytes and days.
    static let sizeChoices: [Int64] = [50_000_000, 100_000_000, 250_000_000, 500_000_000, 1_000_000_000]
    static let ageChoices = [90, 180, 365, 730]
    static let defaultSmallest: Int64 = 100_000_000
    static let defaultAge = 365

    /// The most files listed, biggest first.
    static let limit = 1000

    /// What to walk. Both scopes pass by hidden files and bundles (apps, the Photos library), and
    /// leave out iCloud Drive and cloud storage: moving a file there removes it everywhere, and
    /// iCloud Drive has its own page. Home leaves ~/Library to the other Clean Up tools. Without
    /// Full Disk Access, the folders macOS guards are left out so it never stops to ask.
    static func plan(_ scope: Scope, home: URL, readsProtected: Bool, smallest: Int64) -> (roots: [URL], options: VolumeWalker.Options) {
        var homeSkipped = ["Library/Mobile Documents", "Library/CloudStorage"].map { home.appendingPathComponent($0) }
        if !readsProtected { homeSkipped += FullDiskAccess.guardedFolders(home: home) }
        var options = VolumeWalker.Options(entersPackages: false, skipsHidden: true, smallest: smallest)
        switch scope {
        case .home:
            homeSkipped.append(home.appendingPathComponent("Library"))
            options.skipped = Set(homeSkipped.map(\.path))
            return ([home], options)
        case .wholeDisk:
            let data = VolumeWalker.startupData
            // Other volumes and network shares are mounted in the first three; the last two hold
            // macOS's own downloads, which only macOS can remove.
            let mounts = ["Volumes", "home", "mnt", "System", "MobileSoftwareUpdate"].map { data.appendingPathComponent($0).path }
            // The walk sees the home folder inside the data volume.
            let inData = homeSkipped.map { data.path + $0.path }
            options.skipped = Set(mounts + inData + homeSkipped.map(\.path))
            return ([data], options)
        }
    }

    /// Walks `scope` and returns the biggest files at least `smallest`, biggest first. Files kept
    /// only in iCloud take no space here, so they're left out.
    @concurrent static func find(
        _ scope: Scope,
        home: URL,
        readsProtected: Bool,
        smallest: Int64,
        progress: WalkProgress,
        stop: StopFlag
    ) async -> [LargeFile] {
        let (roots, options) = plan(scope, home: home, readsProtected: readsProtected, smallest: smallest)
        let collected = Collected()
        await VolumeWalker.walk(roots, options: options, progress: progress, stop: stop) { batch in
            collected.add(batch.filter { !$0.isOnlyInCloud && $0.size >= smallest })
        }
        return files(from: collected.files)
    }

    /// The biggest `limit` that can be moved, with kind, shown path, and last-opened date. Files in
    /// folders Sammy can't change, like macOS's or another user's, are left out.
    static func files(from walked: [WalkedFile], limit: Int = limit) -> [LargeFile] {
        let firmlinks = VolumeWalker.firmlinks
        return walked
            .filter { FileManager.default.isWritableFile(atPath: $0.url.deletingLastPathComponent().path) }
            .sorted { $0.size > $1.size }
            .prefix(limit)
            .map { file in
                LargeFile(
                    url: file.url,
                    shown: VolumeWalker.shownURL(file.url, firmlinks: firmlinks),
                    size: file.size,
                    kind: kind(of: file.url),
                    modified: file.modified,
                    lastOpened: lastOpened(file.url)
                )
            }
    }

    static func kind(of url: URL) -> LargeFile.Kind {
        let ending = url.pathExtension.lowercased()
        // macOS reads .bin as MacBinary, an archive; big ones are firmware or game data.
        guard ending != "bin" else { return .other }
        let type = UTType(filenameExtension: ending)
        func conforms(_ types: [UTType]) -> Bool { type.map { type in types.contains { type.conforms(to: $0) } } ?? false }
        if conforms([.movie, .video]) { return .videos }
        if conforms([.audio]) { return .audio }
        if conforms([.diskImage]) || ["iso", "img", "vmdk", "vdi", "vhd", "vhdx", "qcow2", "sparseimage"].contains(ending) { return .diskImages }
        if conforms([.archive]) || ["xip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst", "pkg"].contains(ending) { return .archives }
        if conforms([.image]) { return .pictures }
        if conforms([.pdf, .presentation, .spreadsheet, .text, .epub, .compositeContent])
            || ["pages", "key", "numbers", "doc", "docx", "ppt", "pptx", "xls", "xlsx"].contains(ending) { return .documents }
        return .other
    }

    /// When Spotlight saw it last opened, if it did.
    static func lastOpened(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    /// Files from the walk's threads.
    private final class Collected: Sendable {
        private let state = Mutex<[WalkedFile]>([])
        var files: [WalkedFile] { state.withLock { $0 } }
        func add(_ batch: [WalkedFile]) { state.withLock { $0 += batch } }
    }
}
