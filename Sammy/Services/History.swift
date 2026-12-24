import Foundation
import OSLog

/// A list kept as JSON in Application Support, so it survives quitting and restarting. A dry run
/// keeps it in memory only.
nonisolated struct SavedList<Item: Codable & Sendable>: Sendable {
    /// Nil keeps nothing on disk.
    let url: URL?

    init(url: URL?) {
        self.url = url
    }

    /// The list Sammy keeps under `name`.
    static func live(_ name: String) -> SavedList {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Sammy", isDirectory: true)
        return SavedList(url: folder.appendingPathComponent("\(name).json"))
    }

    /// `live`, or for a dry run nothing on disk. With `-SammyDebugLists <folder>` a dry run keeps
    /// its lists in that folder, so quitting and opening it again can be tried.
    static func kept(_ name: String, isDryRun: Bool) -> SavedList {
        guard isDryRun else { return .live(name) }
        #if DEBUG
        if let folder = UserDefaults.standard.string(forKey: "SammyDebugLists") {
            return SavedList(url: URL(fileURLWithPath: folder).appendingPathComponent("\(name).json"))
        }
        #endif
        return SavedList(url: nil)
    }

    @concurrent
    func load() async -> [Item] {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return try JSONDecoder().decode([Item].self, from: Data(contentsOf: url))
        } catch {
            UnreadableFile.setAside(url)
            Log.apply.error("Couldn't read \(url.lastPathComponent, privacy: .public): \(error.logCode, privacy: .public)")
            return []
        }
    }

    @concurrent
    func save(_ items: [Item]) async {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(to: url, options: .atomic)
        } catch {
            Log.apply.error("Couldn't save \(url.lastPathComponent, privacy: .public): \(error.logCode, privacy: .public)")
        }
    }
}

/// Saves a list in the background, one save after another, so the newest one always wins.
@MainActor
final class ListSaver<Item: Codable & Sendable> {
    let list: SavedList<Item>
    private var last: Task<Void, Never>?

    init(_ list: SavedList<Item>) {
        self.list = list
    }

    func save(_ items: [Item]) {
        last = Task { [previous = last, list] in
            await previous?.value
            await list.save(items)
        }
    }

    /// Returns once everything is on disk.
    func finish() async {
        await last?.value
    }
}

/// Every change Sammy made, with what it overwrote, so any of it can be undone.
typealias HistoryFile = SavedList<HistoryEntry>

/// Changes that wait for the administrator password or a restart, so neither quitting nor
/// restarting the Mac loses them.
typealias WaitingFile = SavedList<SettingsModel.PendingChange>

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
