import AppKit
import OSLog
import SQLite3

/// Counts and clears the traces Wipe Traces covers. Finder's lists go through the same
/// preferences store as every setting and end with one Finder restart, since Finder only reads
/// them at launch. A dry run counts for real and clears nothing.
nonisolated struct TraceWiper: Sendable {
    var preferences: any PreferencesStore
    var relauncher: any AppRelaunching
    /// Launch Services' log of downloads, a SQLite file.
    var downloadLog = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2")
    var clearClipboard: @MainActor @Sendable () -> Void = { NSPasteboard.general.clearContents() }
    var isDryRun: Bool

    /// Finder's recent folders, Go to Folder's history and last entry, and Move and Copy places.
    static let finderKeys = ["FXRecentFolders", "GoToFieldHistory", "GoToField", "RecentMoveAndCopyDestinations"]
        .map { PreferenceKey(domain: "com.apple.finder", key: $0, scope: .user) }

    /// How many entries a trace holds, or nil when that can't be told: the clipboard isn't
    /// read, since reading it is the user's business, and Recent Items is macOS's to show.
    @concurrent
    func count(_ trace: Trace) async -> Int? {
        switch trace {
        case .downloads:
            Self.downloadCount(in: downloadLog)
        case .finderRecents:
            Self.finderKeys.reduce(0) { total, key in
                total + (preferences.count(for: key) ?? (preferences.stored(for: key) == nil ? 0 : 1))
            }
        case .clipboard, .recentItems:
            nil
        }
    }

    /// Clears each trace. Returns the ones that couldn't be cleared.
    @concurrent
    func wipe(_ traces: Set<Trace>) async -> Set<Trace> {
        var failed: Set<Trace> = []
        if traces.contains(.downloads) {
            if isDryRun {
                Log.apply.info("Dry run: would clear the download log")
            } else if !Self.clearDownloads(in: downloadLog) {
                failed.insert(.downloads)
            }
        }
        if traces.contains(.finderRecents) {
            let stored = Self.finderKeys.filter { preferences.stored(for: $0) != nil }
            do {
                for key in stored { try preferences.restore(nil, for: key) }
                if !stored.isEmpty { await relauncher.relaunch([.finder]) }
            } catch {
                failed.insert(.finderRecents)
            }
        }
        if traces.contains(.clipboard) {
            if isDryRun {
                Log.apply.info("Dry run: would clear the clipboard")
            } else {
                await MainActor.run(body: clearClipboard)
            }
        }
        return failed
    }

    // MARK: - The download log

    static func downloadCount(in url: URL) -> Int? {
        guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
        return withDatabase(url, writable: false) { database in
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, "SELECT COUNT(*) FROM LSQuarantineEvent", -1, &statement, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(statement) }
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return Int(sqlite3_column_int64(statement, 0))
        }
    }

    /// Deletes every entry, then compacts the file so the deleted ones don't linger in it.
    static func clearDownloads(in url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        let cleared = withDatabase(url, writable: true) { database in
            sqlite3_exec(database, "DELETE FROM LSQuarantineEvent; VACUUM;", nil, nil, nil) == SQLITE_OK
        }
        if cleared != true { Log.apply.error("Couldn't clear the download log") }
        return cleared == true
    }

    private static func withDatabase<Result>(_ url: URL, writable: Bool, _ body: (OpaquePointer) -> Result?) -> Result? {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(url.path, &database, writable ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let database
        else { return nil }
        // Launch Services may be writing a new entry; wait a moment for it.
        sqlite3_busy_timeout(database, 2_000)
        return body(database)
    }
}
