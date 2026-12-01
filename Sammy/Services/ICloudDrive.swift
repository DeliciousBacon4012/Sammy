import Foundation

/// Whether a file in iCloud Drive takes space on this Mac.
nonisolated enum ICloudStatus: Hashable, Sendable {
    /// Downloaded: removing the download frees its space and keeps it in iCloud.
    case downloaded
    /// Only in iCloud: it takes no space here until it's opened.
    case cloudOnly
}

/// One file, or one document package like a Pages file, in iCloud Drive or an app's folder.
nonisolated struct ICloudFile: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    /// Its full size, in iCloud and once downloaded.
    let size: Int64
    /// What it takes on this Mac now.
    let onMac: Int64
    let modified: Date?
    let status: ICloudStatus
    /// The container folder's name, like "com~apple~CloudDocs".
    let container: String

    var name: String { url.lastPathComponent }
}

/// iCloud Drive itself, or the folder an app keeps in iCloud (often hidden from Finder).
nonisolated struct ICloudContainer: Identifiable, Hashable, Sendable {
    var id: String { url.lastPathComponent }
    let url: URL
    /// The app's bundle identifier; nil for iCloud Drive itself.
    let bundleID: String?
    var size: Int64 = 0
    var onMac: Int64 = 0
    var fileCount = 0

    var isDrive: Bool { bundleID == nil }
}

nonisolated struct ICloudDrive: Sendable {
    /// Biggest first, iCloud Drive itself among them.
    var containers: [ICloudContainer] = []
    var files: [ICloudFile] = []
    /// Folders that couldn't be read.
    var unreadable = 0

    var size: Int64 { containers.reduce(0) { $0 + $1.size } }
    var onMac: Int64 { containers.reduce(0) { $0 + $1.onMac } }

    func biggest(_ count: Int = 50) -> [ICloudFile] {
        Array(files.sorted { $0.size > $1.size }.prefix(count))
    }

    /// Oldest first, by when each last changed.
    func oldest(_ count: Int = 50) -> [ICloudFile] {
        Array(files.filter { $0.modified != nil }.sorted { $0.modified! < $1.modified! }.prefix(count))
    }
}

/// Reads iCloud Drive's folder on this Mac (`~/Library/Mobile Documents`) without opening or
/// downloading anything: names, sizes, dates, and whether each file is downloaded.
nonisolated enum ICloudDriveReader {
    static let root = URL.homeDirectory.appendingPathComponent("Library/Mobile Documents")
    /// The container that is iCloud Drive itself.
    static let driveFolder = "com~apple~CloudDocs"

    typealias StatusReader = @Sendable (URL, URLResourceValues) -> ICloudStatus

    /// The status macOS keeps for each iCloud file.
    static let liveStatus: StatusReader = { _, values in
        values.ubiquitousItemDownloadingStatus == .notDownloaded ? .cloudOnly : .downloaded
    }

    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isPackageKey, .fileSizeKey, .totalFileAllocatedSizeKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey, .isUbiquitousItemKey]

    @concurrent static func read(root: URL = root, status: @escaping StatusReader = liveStatus) async -> ICloudDrive {
        var drive = ICloudDrive()
        guard let folders = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
            drive.unreadable = 1
            return drive
        }
        for folder in folders where (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            if Task.isCancelled { break }
            let name = folder.lastPathComponent
            var container = ICloudContainer(url: folder, bundleID: bundleID(forFolder: name))
            var unreadable = 0
            let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsPackageDescendants]) { _, _ in
                unreadable += 1
                return true
            }
            while let url = enumerator?.nextObject() as? URL {
                guard !skipped(url.lastPathComponent), let values = try? url.resourceValues(forKeys: keys) else { continue }
                let isPackage = values.isPackage == true
                guard values.isRegularFile == true || isPackage else { continue }
                let (size, onMac) = isPackage ? packageSize(url) : (Int64(values.fileSize ?? 0), Int64(values.totalFileAllocatedSize ?? 0))
                let file = ICloudFile(url: url, size: size, onMac: onMac, modified: values.contentModificationDate, status: status(url, values), container: name)
                drive.files.append(file)
                container.size += size
                container.onMac += onMac
                container.fileCount += 1
            }
            drive.unreadable += unreadable
            drive.containers.append(container)
        }
        drive.containers.sort { $0.size > $1.size }
        return drive
    }

    /// Files with exactly the same contents, biggest groups first: same size, then the same
    /// SHA-256. Only files on this Mac are given, since reading the others would download them.
    @concurrent static func duplicates(in files: [ICloudFile]) async -> [[ICloudFile]] {
        let bySize = Dictionary(grouping: files.filter { $0.size > 0 }, by: \.size).values.filter { $0.count > 1 }
        var groups: [[ICloudFile]] = []
        for candidates in bySize {
            if Task.isCancelled { break }
            let byHash = Dictionary(grouping: candidates) { FileHasher.hash($0.url, .sha256) ?? $0.url.path }
            groups += byHash.values.filter { $0.count > 1 }.map { $0.sorted { $0.url.path < $1.url.path } }
        }
        // The most space to win back first: each copy past the first.
        return groups.sorted { $0[0].size * Int64($0.count - 1) > $1[0].size * Int64($1.count - 1) }
    }

    /// "iCloud~com~apple~Pages" and "57T9237FN3~net~whatsapp~WhatsApp" name the app that
    /// keeps them; "com~apple~CloudDocs" is iCloud Drive itself.
    static func bundleID(forFolder name: String) -> String? {
        guard name != driveFolder else { return nil }
        var parts = name.split(separator: "~").map(String.init)
        if parts.first == "iCloud" {
            parts.removeFirst()
        } else if let first = parts.first, first.count == 10, first.allSatisfy({ $0.isUppercase || $0.isNumber }) {
            // A team identifier before the app's.
            parts.removeFirst()
        }
        return parts.isEmpty ? nil : parts.joined(separator: ".")
    }

    private static func skipped(_ name: String) -> Bool {
        name == ".DS_Store" || name == "Icon\r"
    }

    /// A document package's full size and what it takes here, from the files inside it.
    private static func packageSize(_ url: URL) -> (Int64, Int64) {
        var size: Int64 = 0
        var onMac: Int64 = 0
        let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .totalFileAllocatedSizeKey, .isRegularFileKey], options: [])
        while let file = enumerator?.nextObject() as? URL {
            guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey, .isRegularFileKey]), values.isRegularFile == true else { continue }
            size += Int64(values.fileSize ?? 0)
            onMac += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return (size, onMac)
    }
}
