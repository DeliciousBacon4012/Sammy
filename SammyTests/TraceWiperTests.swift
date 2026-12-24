import SQLite3
import XCTest
@testable import Sammy

@MainActor
final class TraceWiperTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyTraces-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The download log empties, and what was in it is gone from the file, not just unlinked.
    func testClearsDownloads() async throws {
        let log = try makeDownloadLog(urls: (1...40).map { "https://example.com/secret-\($0).dmg" })
        let wiper = TraceWiper(preferences: FakePreferences(), relauncher: FakeRelauncher(), downloadLog: log, isDryRun: false)
        let before = await wiper.count(.downloads)
        XCTAssertEqual(before, 40)

        let failed = await wiper.wipe([.downloads])
        XCTAssertTrue(failed.isEmpty)
        let after = await wiper.count(.downloads)
        XCTAssertEqual(after, 0)
        let bytes = try Data(contentsOf: log)
        XCTAssertNil(bytes.range(of: Data("secret-1".utf8)), "Compacted, so the old entries aren't left in the file")

        // No log yet counts as empty, and clearing it is nothing to do.
        let missing = TraceWiper(preferences: FakePreferences(), relauncher: FakeRelauncher(), downloadLog: folder.appendingPathComponent("none"), isDryRun: false)
        let none = await missing.count(.downloads)
        XCTAssertEqual(none, 0)
        let missingFailed = await missing.wipe([.downloads])
        XCTAssertTrue(missingFailed.isEmpty)
    }

    /// Finder's lists are counted and removed, then Finder restarts once to forget them.
    func testClearsFinderRecents() async throws {
        let preferences = FakePreferences()
        preferences["com.apple.finder", "FXRecentFolders"] = .strings(["Downloads", "Taxes"])
        preferences["com.apple.finder", "GoToFieldHistory"] = .strings(["~/Private/"])
        preferences["com.apple.finder", "GoToField"] = .string("~/Private/")
        preferences["com.apple.finder", "ShowPathbar"] = .bool(true)
        let relauncher = FakeRelauncher()
        let wiper = TraceWiper(preferences: preferences, relauncher: relauncher, downloadLog: folder.appendingPathComponent("none"), isDryRun: false)
        let count = await wiper.count(.finderRecents)
        XCTAssertEqual(count, 4)

        let failed = await wiper.wipe([.finderRecents])
        XCTAssertTrue(failed.isEmpty)
        let after = await wiper.count(.finderRecents)
        XCTAssertEqual(after, 0)
        XCTAssertEqual(preferences["com.apple.finder", "ShowPathbar"], .bool(true), "Other Finder settings stay")
        XCTAssertEqual(relauncher.relaunched, [[.finder]])

        // Nothing left to clear: no restart.
        _ = await wiper.wipe([.finderRecents])
        XCTAssertEqual(relauncher.relaunched.count, 1)
    }

    /// The clipboard is cleared without being read; a dry run clears nothing.
    func testClipboardAndDryRun() async throws {
        let clears = Counter()
        let log = try makeDownloadLog(urls: ["https://example.com/a.zip"])
        let preferences = FakePreferences()
        preferences["com.apple.finder", "FXRecentFolders"] = .strings(["Downloads"])
        let dryRun = TraceWiper(preferences: preferences, relauncher: FakeRelauncher(), downloadLog: log, clearClipboard: { clears.value += 1 }, isDryRun: true)
        let clipboardCount = await dryRun.count(.clipboard)
        XCTAssertNil(clipboardCount, "Never read")
        _ = await dryRun.wipe([.downloads, .clipboard])
        let kept = await dryRun.count(.downloads)
        XCTAssertEqual(kept, 1)
        XCTAssertEqual(clears.value, 0)

        let live = TraceWiper(preferences: preferences, relauncher: FakeRelauncher(), downloadLog: log, clearClipboard: { clears.value += 1 }, isDryRun: false)
        let failed = await live.wipe([.clipboard, .recentItems])
        XCTAssertTrue(failed.isEmpty)
        XCTAssertEqual(clears.value, 1)
        XCTAssertFalse(Trace.recentItems.isWipeable)
    }

    /// Commands, previews, and crash reports go; everything beside them stays. A dry run keeps all.
    func testClearsHistoryPreviewsAndCrashReports() async throws {
        func write(_ path: String, _ text: String) throws {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path) }
        try write(".zsh_history", "ls\nssh secret\n")
        try write(".zsh_sessions/A.history", "ls\n")
        try write(".zsh_sessions/B.historynew", "ls\n")
        try write(".zsh_sessions/A.session", "state")
        try write("Library/Logs/DiagnosticReports/App.ips", "crash")
        try write("Library/Logs/DiagnosticReports/Retired/Old.ips", "crash")
        try write("Library/Logs/Other.log", "log")
        let all: Set<Trace> = [.terminalHistory, .previews, .crashReports]
        let commands = FakeCommands()
        commands.set(.qlmanage, ["-r", "cache"], "")
        var wiper = TraceWiper(preferences: FakePreferences(), relauncher: FakeRelauncher(), downloadLog: folder.appendingPathComponent("none"), home: folder, commands: commands, isDryRun: true)
        _ = await wiper.wipe(all)
        XCTAssertTrue(commands.runs.isEmpty)
        let commandCount = await wiper.count(.terminalHistory)
        let reports = await wiper.count(.crashReports)
        XCTAssertEqual(commandCount, 2)
        XCTAssertEqual(reports, 2)

        wiper.isDryRun = false
        let failed = await wiper.wipe(all)
        XCTAssertTrue(failed.isEmpty)
        XCTAssertEqual(commands.runs, [["-r", "cache"]])
        let commandsLeft = await wiper.count(.terminalHistory)
        let reportsLeft = await wiper.count(.crashReports)
        XCTAssertEqual(commandsLeft, 0)
        XCTAssertEqual(reportsLeft, 0)
        XCTAssertTrue(exists(".zsh_history"), "Emptied, not deleted")
        XCTAssertFalse(exists(".zsh_sessions/A.history"))
        XCTAssertFalse(exists(".zsh_sessions/B.historynew"))
        XCTAssertTrue(exists(".zsh_sessions/A.session"))
        XCTAssertTrue(exists("Library/Logs/Other.log"))

        commands.set(.qlmanage, ["-r", "cache"], status: 1, "")
        let refused = await wiper.wipe([.previews])
        XCTAssertEqual(refused, [.previews])
        XCTAssertFalse(Trace.terminalHistory.isIncludedAtFirst)
    }

    // MARK: - Helpers

    /// A download log shaped like Launch Services' own, with one entry per URL.
    private func makeDownloadLog(urls: [String]) throws -> URL {
        let url = folder.appendingPathComponent("QuarantineEventsV2")
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        let rows = urls.enumerated().map { "('\(UUID().uuidString)', \($0.offset), 'com.apple.Safari', '\($0.element)')" }
        let sql = """
            CREATE TABLE LSQuarantineEvent (LSQuarantineEventIdentifier TEXT PRIMARY KEY NOT NULL, LSQuarantineTimeStamp REAL, LSQuarantineAgentBundleIdentifier TEXT, LSQuarantineDataURLString TEXT);
            INSERT INTO LSQuarantineEvent VALUES \(rows.joined(separator: ", "));
            """
        XCTAssertEqual(sqlite3_exec(database, sql, nil, nil, nil), SQLITE_OK)
        return url
    }
}

@MainActor
private final class Counter {
    var value = 0
}
