import XCTest
@testable import Sammy

/// System Junk's finder, on a made-up home and Library.
final class SystemJunkTests: XCTestCase {
    private var root: URL!
    private var home: URL { root.appendingPathComponent("home") }
    private var library: URL { root.appendingPathComponent("Library") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("junk-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func file(_ url: URL, _ text: String = "x", modified: Date? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        return url
    }

    private func find(running: Set<String> = [], now: Date = .now) -> [JunkItem] {
        SystemJunk.find(home: home, library: library, running: running, now: now)
    }

    func testCachesLeaveDeveloperFoldersAndEmptyOnesOutAndKeepAppleAndOpenApps() throws {
        let caches = home.appendingPathComponent("Library/Caches")
        try file(caches.appendingPathComponent("com.example.Editor/a.db"))
        try file(caches.appendingPathComponent("com.example.Open/a.db"))
        try file(caches.appendingPathComponent("com.apple.Safari/a.db"))
        try file(caches.appendingPathComponent("Homebrew/downloads/x.tar"))
        try FileManager.default.createDirectory(at: caches.appendingPathComponent("com.example.Empty/sub"), withIntermediateDirectories: true)

        let all = find(running: ["com.example.Open"])
        let items = all.filter { $0.kind == .userCaches }
        XCTAssertEqual(items.map(\.title), ["com.example.Editor", "com.example.Open"])
        XCTAssertEqual(items.map(\.keepsByDefault), [false, true])
        XCTAssertNotNil(items[1].reason)
        XCTAssertEqual(items[0].leftover.kind, .caches)
        let macOS = all.filter { $0.kind == .macOSCaches }
        XCTAssertEqual(macOS.map(\.title), ["com.apple.Safari"])
        XCTAssertEqual(macOS.first?.keepsByDefault, true)
    }

    func testLogsAndCrashReports() throws {
        let logs = home.appendingPathComponent("Library/Logs")
        try file(logs.appendingPathComponent("DiagnosticReports/App.ips"))
        try file(logs.appendingPathComponent("SomeApp/log.txt"))
        let items = find().filter { $0.kind == .logs }
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items.contains { $0.url.lastPathComponent == "DiagnosticReports" && $0.title == "Crash Reports" })
        XCTAssertTrue(items.allSatisfy { $0.leftover.kind == .logs && !$0.keepsByDefault })
    }

    func testSystemFilesLeaveApplesAloneAndAskForThePasswordWhenNotWritable() throws {
        try file(library.appendingPathComponent("Caches/com.apple.iconservices/x"))
        try file(library.appendingPathComponent("Caches/com.vendor.Agent/x"))
        try file(library.appendingPathComponent("Logs/Vendor/x.log"))
        var items = find().filter { $0.kind == .systemFiles }
        XCTAssertEqual(items.map(\.title).sorted(), ["Vendor", "com.vendor.Agent"])
        XCTAssertTrue(items.allSatisfy { !$0.needsAdmin && !$0.keepsByDefault })

        let caches = library.appendingPathComponent("Caches")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: caches.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: caches.path) }
        items = find().filter { $0.kind == .systemFiles && $0.title == "com.vendor.Agent" }
        XCTAssertEqual(items.first?.needsAdmin, true)
        XCTAssertEqual(items.first?.keepsByDefault, true)
        XCTAssertEqual(items.first?.leftover.needsAdmin, true)
    }

    func testInstallersFromThisWeekStartUnticked() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let downloads = home.appendingPathComponent("Downloads")
        try file(downloads.appendingPathComponent("Old.dmg"), modified: now.addingTimeInterval(-30 * 86_400))
        try file(downloads.appendingPathComponent("New.PKG"), modified: now.addingTimeInterval(-86_400))
        try file(downloads.appendingPathComponent("Notes.pdf"), modified: now.addingTimeInterval(-30 * 86_400))
        let items = find(now: now).filter { $0.kind == .installers }
        XCTAssertEqual(items.map(\.title), ["New.PKG", "Old.dmg"])
        XCTAssertEqual(items.map(\.keepsByDefault), [true, false])
    }

    func testDeviceUpdatesAndMailDownloads() throws {
        try file(home.appendingPathComponent("Library/iTunes/iPhone Software Updates/iPhone.ipsw"))
        try file(home.appendingPathComponent("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/A/report.pdf"))
        let items = find()
        XCTAssertEqual(items.filter { $0.kind == .deviceUpdates }.count, 1)
        XCTAssertEqual(items.filter { $0.kind == .mailDownloads }.count, 1)
    }

    func testWithoutFullDiskAccessDownloadsAndMailArentRead() throws {
        try file(home.appendingPathComponent("Downloads/Old.dmg"), modified: .distantPast)
        try file(home.appendingPathComponent("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/A/report.pdf"))
        let items = SystemJunk.find(home: home, library: library, running: [], readsProtected: false)
        XCTAssertFalse(items.contains { $0.kind == .installers || $0.kind == .mailDownloads })
    }

    func testOnlyPreferencesThatDontOpenAreBroken() throws {
        let prefs = home.appendingPathComponent("Library/Preferences")
        let good = try PropertyListSerialization.data(fromPropertyList: ["a": 1], format: .binary, options: 0)
        try FileManager.default.createDirectory(at: prefs, withIntermediateDirectories: true)
        try good.write(to: prefs.appendingPathComponent("com.example.good.plist"))
        try file(prefs.appendingPathComponent("com.example.bad.plist"), "not a plist {")
        let unreadable = try file(prefs.appendingPathComponent("com.example.locked.plist"), "also not {")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable.path) }
        let items = find().filter { $0.kind == .brokenPreferences }
        XCTAssertEqual(items.map(\.title), ["com.example.bad.plist"])
    }
}
