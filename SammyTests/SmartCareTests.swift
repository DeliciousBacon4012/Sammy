import XCTest
@testable import Sammy

/// Smart Care's cards, on a made-up home. Suspicious Items isn't scanned here: it reads this Mac.
@MainActor
final class SmartCareTests: XCTestCase {
    private var root: URL!
    private var suite: String!
    private var defaults: UserDefaults!
    private var home: URL { root.appendingPathComponent("home") }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("care-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        suite = root.appendingPathComponent("defaults").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func model(now: Date = .now, malware: MalwareScanModel? = nil) -> SmartCareModel {
        let services = AppsServices(trash: FakeTrash(folder: root.appendingPathComponent("Trash")), admin: FakeAdminRunner(), running: FakeRunningApps(), log: RemovalLog(url: nil), hasFullDiskAccess: true, isDryRun: false)
        let apps = AppsModel(services: services, roots: [], locations: [], defaults: defaults)
        let commands = FakeCommands()
        return SmartCareModel(
            junk: SystemJunkModel(apps: apps, home: home, library: root.appendingPathComponent("Library")),
            suspicious: SuspiciousModel(finder: SuspiciousFinder(startup: StartupItemsReader(commands: commands, uid: 501), commands: commands)),
            orphans: OrphansModel(apps: apps, defaults: defaults) { _ in false },
            large: LargeFilesModel(apps: apps, home: home, defaults: defaults),
            duplicates: DuplicatesModel(apps: apps, home: home),
            maintenance: MaintenanceModel(admin: FakeAdminRunner(), commands: commands, defaults: defaults, isDryRun: false),
            malware: malware,
            now: { now })
    }

    func testCardsWaitForTheirCheckAndMaintenanceIsDueAfterAMonth() async throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        defaults.set([MaintenanceTask.flushDNS.rawValue: now.addingTimeInterval(-86_400), MaintenanceTask.verifyDisk.rawValue: now.addingTimeInterval(-40 * 86_400)], forKey: MaintenanceModel.lastRunKey)
        let care = model(now: now)
        for card in SmartCareModel.Card.allCases where card != .performance {
            XCTAssertNil(care.result(card), "\(card) waits for its check")
        }
        XCTAssertEqual(care.dueTasks.count, 5, "Only Flush DNS ran this month")
        XCTAssertEqual(care.result(.performance)?.needsLook, true)
        XCTAssertFalse(care.canRun(.performance), "Maintenance asks for a password: it's reviewed on its page")
        XCTAssertEqual(SmartCareModel.Card.allCases.map(\.page), [.systemJunk, .suspicious, .orphans, .maintenance, .largeFiles, .duplicates])
        XCTAssertEqual(care.page(.protection), .suspicious, "No malware scan ran")
    }

    /// Nothing to free isn't the same as nothing to look at: upkeep is due and never takes space,
    /// and neither does malware.
    func testItNeverSaysAllClearWhileACardNeedsALook() async throws {
        let care = model()
        await care.scan()
        // Protection reads the Mac the test runs on, so how many need a look isn't fixed.
        XCTAssertEqual(care.result(.performance)?.needsLook, true)
        XCTAssertEqual(care.verdict, "\(care.lookCount) to look at")
        XCTAssertEqual(SmartCareModel.verdict(malware: nil, size: 0, lookCount: 0), "All clear")
        XCTAssertEqual(SmartCareModel.verdict(malware: "1 malware match", size: 5_000_000, lookCount: 2), "1 malware match",
                       "Malware comes before space to free")
    }

    func testCleanupRunsOnlyTheTickedJunk() async throws {
        let cache = home.appendingPathComponent("Library/Caches/com.example.Editor")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(count: 200_000).write(to: cache.appendingPathComponent("a.db"))
        let care = model()
        care.junk.find()
        await care.junk.waitForFinding()
        let cleanup = try XCTUnwrap(care.result(.cleanup))
        XCTAssertTrue(cleanup.needsLook)
        XCTAssertGreaterThan(cleanup.size, 0)
        XCTAssertTrue(care.canRun(.cleanup))
        XCTAssertFalse(care.canRun(.largeFiles), "Big files are chosen by hand")

        await care.clean()
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path), "Moved to the (fake) Trash")
        XCTAssertEqual(care.result(.cleanup)?.needsLook, false)
    }

    /// Protection runs a Quick malware scan beside Suspicious Items, and Review opens Malware
    /// Scan when it found something.
    func testProtectionRunsAQuickMalwareScan() async throws {
        let rules = root.appendingPathComponent("test.yara")
        try Data(#"rule Marker { meta: description = "MACOS.MARKER" strings: $a = "sammy-yara-marker" condition: $a }"#.utf8).write(to: rules)
        let agent = root.appendingPathComponent("Shared/agent")
        try FileManager.default.createDirectory(at: agent.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nsammy-yara-marker".utf8).write(to: agent)
        let malware = MalwareScanModel(xprotect: nil, extraRules: [rules], defaults: defaults) { _ in
            MalwareScanner.Plan(folders: [agent.deletingLastPathComponent()], onlyPrograms: true)
        }
        let care = model(malware: malware)
        await care.scan()
        XCTAssertEqual(malware.scannedMode, .quick)
        let protection = try XCTUnwrap(care.result(.protection))
        XCTAssertEqual(protection.headline, "1 malware match")
        XCTAssertTrue(protection.needsLook)
        XCTAssertEqual(care.page(.protection), .malwareScan)
    }
}
