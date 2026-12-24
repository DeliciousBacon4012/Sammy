import Foundation
import OSLog

/// Every change Sammy made, with what it overwrote, so any of it can be undone, even after
/// quitting. Kept in Application Support; a dry run keeps it in memory only.
nonisolated struct HistoryFile: Sendable {
    /// Nil keeps nothing on disk.
    let url: URL?

    static func live() -> HistoryFile {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Sammy", isDirectory: true)
        return HistoryFile(url: folder.appendingPathComponent("History.json"))
    }

    @concurrent
    func load() async -> [HistoryEntry] {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return try JSONDecoder().decode([HistoryEntry].self, from: Data(contentsOf: url))
        } catch {
            UnreadableFile.setAside(url)
            Log.apply.error("Couldn't read the history: \(error.logCode, privacy: .public)")
            return []
        }
    }

    @concurrent
    func save(_ entries: [HistoryEntry]) async {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: url, options: .atomic)
        } catch {
            Log.apply.error("Couldn't save the history: \(error.logCode, privacy: .public)")
        }
    }
}

/// Restarts the system processes that read their settings only at launch: the Dock, Finder, the
/// menu bar, and AirDrop's sharingd. macOS relaunches each the moment it quits, as after
/// `killall Dock`. Regular apps are never quit for you.
nonisolated protocol AppRelaunching: Sendable {
    func relaunch(_ processes: Set<RelaunchedApp>) async
}

nonisolated struct SystemRelauncher: AppRelaunching {
    var commands: any CommandRunning
    var isDryRun: Bool

    func relaunch(_ processes: Set<RelaunchedApp>) async {
        for process in processes.filter({ !$0.isRegularApp }).sorted(by: { $0.rawValue < $1.rawValue }) {
            if isDryRun {
                Log.apply.info("Dry run: would restart \(process.rawValue, privacy: .public)")
            } else {
                _ = await commands.run(.killall, [process.rawValue])
            }
        }
    }
}
