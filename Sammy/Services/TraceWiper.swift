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
    /// Where Terminal's history and crash reports are.
    var home = FileManager.default.homeDirectoryForCurrentUser
    var commands: any CommandRunning = ProcessRunner(timeout: .seconds(20))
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
        case .terminalHistory:
            Self.commandCount(in: home)
        case .crashReports:
            Self.crashReports(in: home).count
        case .clipboard, .previews, .recentItems:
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
        if traces.contains(.terminalHistory) {
            if isDryRun {
                Log.apply.info("Dry run: would clear Terminal's history")
            } else if !Self.clearHistory(in: home) {
                failed.insert(.terminalHistory)
            }
        }
        if traces.contains(.previews) {
            if isDryRun {
                Log.apply.info("Dry run: would clear Quick Look's previews")
            } else if await commands.run(.qlmanage, ["-r", "cache"])?.status != 0 {
                failed.insert(.previews)
            }
        }
        if traces.contains(.crashReports) {
            if isDryRun {
                Log.apply.info("Dry run: would delete crash reports")
            } else {
                for report in Self.crashReports(in: home) { try? FileManager.default.removeItem(at: report) }
                if !Self.crashReports(in: home).isEmpty { failed.insert(.crashReports) }
            }
        }
        return failed
    }

    // MARK: - Terminal's history

    /// The shells' own history files.
    private static func historyFiles(in home: URL) -> [URL] {
        [".zsh_history", ".bash_history"].map { home.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Copies zsh and bash keep for each Terminal window. The windows' other saved state stays.
    private static func windowHistories(in home: URL) -> [URL] {
        [".zsh_sessions", ".bash_sessions"].flatMap { folder in
            files(in: home.appendingPathComponent(folder)).filter { ["history", "historynew"].contains($0.pathExtension) }
        }
    }

    /// Lines in the main files. The windows' copies repeat them.
    static func commandCount(in home: URL) -> Int? {
        var lines = 0
        for file in historyFiles(in: home) {
            guard let data = try? Data(contentsOf: file) else { return nil }
            lines += data.count { $0 == UInt8(ascii: "\n") }
        }
        return lines
    }

    /// Empties the main files in place, which keeps their permissions, and deletes the windows' copies.
    static func clearHistory(in home: URL) -> Bool {
        do {
            for file in historyFiles(in: home) {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.truncate(atOffset: 0)
            }
            for file in windowHistories(in: home) { try FileManager.default.removeItem(at: file) }
            return true
        } catch {
            Log.apply.error("Couldn't clear Terminal's history")
            return false
        }
    }

    // MARK: - Crash reports

    static func crashReports(in home: URL) -> [URL] {
        let folder = home.appendingPathComponent("Library/Logs/DiagnosticReports")
        return files(in: folder) + files(in: folder.appendingPathComponent("Retired"))
    }

    /// The plain files right inside a folder; links and folders are left alone.
    private static func files(in folder: URL) -> [URL] {
        let found = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        return (found ?? []).filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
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
