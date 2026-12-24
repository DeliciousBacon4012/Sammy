import AppKit
import OSLog

/// Moves files to the Trash and back. Without Full Disk Access Sammy can't list the Trash, but
/// it can still move a file in and out by its exact path.
nonisolated protocol Trashing: Sendable {
    /// The user's Trash, where admin moves go.
    var folder: URL { get }
    /// Moves an item the user can move to the Trash. Returns where it went.
    func trash(_ url: URL) throws -> URL
    /// Moves an item back from the Trash to where it was.
    func putBack(_ trashed: URL, to original: URL) throws
    /// Deletes an item in the Trash for good.
    func erase(_ trashed: URL) throws
}

nonisolated struct LiveTrash: Trashing {
    var folder: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash") }

    func trash(_ url: URL) throws -> URL {
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        return (result as URL?) ?? folder.appendingPathComponent(url.lastPathComponent)
    }

    func putBack(_ trashed: URL, to original: URL) throws {
        try FileManager.default.moveItem(at: trashed, to: original)
    }

    func erase(_ trashed: URL) throws {
        try FileManager.default.removeItem(at: trashed)
    }
}

/// For `-SammyDryRun 1`: logs each move and moves nothing.
nonisolated struct DryRunTrash: Trashing {
    var folder: URL { LiveTrash().folder }

    func trash(_ url: URL) throws -> URL {
        Log.apply.info("Dry run: would move \(url.path, privacy: .public) to the Trash")
        return folder.appendingPathComponent(url.lastPathComponent)
    }

    func putBack(_ trashed: URL, to original: URL) throws {
        Log.apply.info("Dry run: would put \(original.path, privacy: .public) back")
    }

    func erase(_ trashed: URL) throws {
        Log.apply.info("Dry run: would erase \(trashed.path, privacy: .public) from the Trash")
    }
}

/// A Trash that's a plain folder. A dry run's Compress uses one in the temporary folder, so
/// Replace Originals can be tried for real without touching the real Trash.
nonisolated struct FolderTrash: Trashing {
    let folder: URL

    static let dryRun = FolderTrash(folder: FileManager.default.temporaryDirectory.appendingPathComponent("Sammy Dry Run Trash"))

    func trash(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent("\(UUID().uuidString) \(url.lastPathComponent)")
        try FileManager.default.moveItem(at: url, to: destination)
        Log.apply.info("Dry run: moved \(url.lastPathComponent, privacy: .public) to \(folder.path, privacy: .public) instead of the Trash")
        return destination
    }

    func putBack(_ trashed: URL, to original: URL) throws {
        try FileManager.default.moveItem(at: trashed, to: original)
    }

    func erase(_ trashed: URL) throws {
        try FileManager.default.removeItem(at: trashed)
    }
}

/// Apps that are open, and quitting them before they're removed.
nonisolated protocol RunningApps: Sendable {
    func isRunning(_ bundleID: String) async -> Bool
    /// Asks the app to quit, as its Quit command does, and waits a few seconds. Returns whether it quit.
    func quit(_ bundleID: String) async -> Bool
}

nonisolated struct LiveRunningApps: RunningApps {
    var isDryRun: Bool

    func isRunning(_ bundleID: String) async -> Bool {
        await MainActor.run { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
    }

    func quit(_ bundleID: String) async -> Bool {
        if isDryRun {
            Log.apply.info("Dry run: would quit \(bundleID, privacy: .public)")
            return true
        }
        await MainActor.run {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) { app.terminate() }
        }
        // The app may ask to save documents first; give it a moment.
        for _ in 0..<25 {
            try? await Task.sleep(for: .milliseconds(200))
            if await !isRunning(bundleID) { return true }
        }
        return false
    }
}

/// Apps and files Sammy moved to the Trash, so they can be put back, even after quitting.
/// Kept in Application Support; a dry run keeps it in memory only.
nonisolated struct RemovalLog: Sendable {
    let url: URL?

    static func live() -> RemovalLog {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Sammy", isDirectory: true)
        return RemovalLog(url: folder.appendingPathComponent("Removals.json"))
    }

    @concurrent
    func load() async -> [Removal] {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return try JSONDecoder().decode([Removal].self, from: Data(contentsOf: url))
        } catch {
            UnreadableFile.setAside(url)
            Log.apply.error("Couldn't read the removals: \(error.logCode, privacy: .public)")
            return []
        }
    }

    @concurrent
    func save(_ removals: [Removal]) async {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(removals).write(to: url, options: .atomic)
        } catch {
            Log.apply.error("Couldn't save the removals: \(error.logCode, privacy: .public)")
        }
    }
}

/// One Move to Trash: what moved, and where to, so it can go back.
nonisolated struct Removal: Codable, Identifiable, Hashable, Sendable {
    struct Item: Codable, Hashable, Sendable {
        let original: String
        let trashed: String
        /// Moved as root, so putting it back needs the password again.
        let byAdmin: Bool
        let owner: Int
        let group: Int
    }

    var id = UUID()
    let appName: String
    let date: Date
    var items: [Item]
}

/// Everything the Apps section needs to remove apps, put together once.
nonisolated struct AppsServices: Sendable {
    var trash: any Trashing
    var admin: any AdminRunning
    var running: any RunningApps
    var log: RemovalLog
    var hasFullDiskAccess: Bool
    var isDryRun: Bool

    static func live(dryRun: Bool) -> AppsServices {
        AppsServices(
            trash: dryRun ? DryRunTrash() : LiveTrash(),
            admin: dryRun ? DryRunAdminRunner() : PasswordPromptRunner(),
            running: LiveRunningApps(isDryRun: dryRun),
            log: dryRun ? RemovalLog(url: nil) : .live(),
            hasFullDiskAccess: FullDiskAccess.isGranted,
            isDryRun: dryRun
        )
    }
}
