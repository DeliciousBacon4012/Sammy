import AppKit
import Foundation
import Observation
import OSLog

/// Removes a file's download or downloads it again; iCloud keeps the file either way.
nonisolated protocol ICloudFileActing: Sendable {
    func removeDownload(_ url: URL) throws
    func download(_ url: URL) throws
}

nonisolated struct LiveICloudFiles: ICloudFileActing {
    func removeDownload(_ url: URL) throws { try FileManager.default.evictUbiquitousItem(at: url) }
    func download(_ url: URL) throws { try FileManager.default.startDownloadingUbiquitousItem(at: url) }
}

/// Dry runs only say what they would do.
nonisolated struct DryRunICloudFiles: ICloudFileActing {
    func removeDownload(_ url: URL) throws { Log.app.info("Dry run: would remove the download of \(url.lastPathComponent, privacy: .public)") }
    func download(_ url: URL) throws { Log.app.info("Dry run: would download \(url.lastPathComponent, privacy: .public)") }
}

/// Clean Up › iCloud Drive: one read of iCloud Drive and each app's folder, and what's been
/// done to its files since.
@Observable
final class ICloudDriveModel {
    private(set) var drive: ICloudDrive?
    private(set) var isReading = false
    /// Each container's app name, read once after the folders are.
    private(set) var appNames: [String: String] = [:]
    /// Downloads removed or asked for since the read, so rows change before the next one.
    private(set) var changed: [URL: ICloudStatus] = [:]
    var errorMessage: String?
    /// Groups of files with the same contents, once they've been looked for.
    private(set) var duplicates: [[ICloudFile]]?
    private(set) var isFindingDuplicates = false

    @ObservationIgnored private let root: URL
    @ObservationIgnored private let readStatus: ICloudDriveReader.StatusReader
    @ObservationIgnored private let files: any ICloudFileActing
    @ObservationIgnored private let trash: any Trashing
    @ObservationIgnored private var task: Task<Void, Never>?

    init(root: URL = ICloudDriveReader.root, status: @escaping ICloudDriveReader.StatusReader = ICloudDriveReader.liveStatus, files: any ICloudFileActing = LiveICloudFiles(), trash: any Trashing = LiveTrash()) {
        self.root = root
        readStatus = status
        self.files = files
        self.trash = trash
    }

    func read() {
        guard !isReading else { return }
        isReading = true
        task = Task {
            let read = await ICloudDriveReader.read(root: root, status: readStatus)
            appNames = Dictionary(uniqueKeysWithValues: read.containers.map { ($0.id, Self.name(of: $0)) })
            changed = [:]
            duplicates = nil
            drive = read
            isReading = false
        }
    }

    func waitUntilRead() async {
        await task?.value
    }

    /// Compares the files on this Mac; ones only in iCloud would have to download first.
    func findDuplicates() {
        guard let files = drive?.files, !isFindingDuplicates else { return }
        isFindingDuplicates = true
        let onMac = files.filter { status(of: $0) == .downloaded }
        task = Task {
            duplicates = await ICloudDriveReader.duplicates(in: onMac)
            isFindingDuplicates = false
        }
    }

    func status(of file: ICloudFile) -> ICloudStatus {
        changed[file.url] ?? file.status
    }

    /// What a folder takes on this Mac, counting downloads removed or asked for since the read.
    func onMac(_ container: ICloudContainer) -> Int64 {
        container.onMac + change(in: { $0.container == container.id })
    }

    /// The same for everything.
    var onMac: Int64 {
        (drive?.onMac ?? 0) + change(in: { _ in true })
    }

    private func change(in included: (ICloudFile) -> Bool) -> Int64 {
        guard !changed.isEmpty, let files = drive?.files else { return 0 }
        return files.reduce(0) { total, file in
            guard included(file), let now = changed[file.url], now != file.status else { return total }
            // A removed download frees what it took; a new one will take its full size.
            return total + (now == .cloudOnly ? -file.onMac : file.size - file.onMac)
        }
    }

    func name(of container: ICloudContainer) -> String {
        appNames[container.id] ?? container.id
    }

    /// Frees the space on this Mac; the file stays in iCloud and downloads when it's opened.
    func removeDownload(_ file: ICloudFile) {
        do {
            try files.removeDownload(file.url)
            changed[file.url] = .cloudOnly
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func download(_ file: ICloudFile) {
        do {
            try files.download(file.url)
            changed[file.url] = .downloaded
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Goes to the Trash; iCloud keeps it in Recently Deleted for 30 days.
    func moveToTrash(_ file: ICloudFile) {
        do {
            _ = try trash.trash(file.url)
            changed[file.url] = nil
            drive?.files.removeAll { $0.id == file.id }
            duplicates = duplicates?.map { $0.filter { $0.id != file.id } }.filter { $0.count > 1 }
            if let index = drive?.containers.firstIndex(where: { $0.id == file.container }) {
                drive?.containers[index].size -= file.size
                drive?.containers[index].onMac -= file.onMac
                drive?.containers[index].fileCount -= 1
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The app's own name, or iCloud Drive, or the folder's name when the app isn't here.
    private static func name(of container: ICloudContainer) -> String {
        guard let bundleID = container.bundleID else { return String(localized: "iCloud Drive") }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }
}
