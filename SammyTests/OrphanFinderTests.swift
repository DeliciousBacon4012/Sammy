import XCTest
@testable import Sammy

final class OrphanFinderTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("SammyOrphans-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    /// Only the folders inside the test's home, never the real ones.
    private var locations: [LeftoverLocation] {
        LeftoverLocation.standard(home: home).filter { $0.url.path.hasPrefix(home.path) }
    }

    private func make(_ paths: [String]) throws {
        for path in paths {
            let url = home.appendingPathComponent("Library").appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if url.pathExtension == "plist" {
                try Data("x".utf8).write(to: url)
            } else {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }
    }

    private func launchItem(_ path: String, program: String) throws {
        let url = home.appendingPathComponent("Library").appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plist: [String: Any] = ["Label": url.deletingPathExtension().lastPathComponent, "ProgramArguments": [program, "--run"]]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url)
    }

    private func identity(_ name: String, _ ids: [String], team: String? = nil, groups: [String] = []) -> AppIdentity {
        AppIdentity(url: URL(fileURLWithPath: "/Applications/\(name).app"), name: name, bundleIDs: ids, teamID: team, appGroups: groups, isApple: false)
    }

    private func find(_ installed: [AppIdentity], known: Set<String> = []) -> [OrphanGroup] {
        OrphanFinder.find(installed: installed, locations: locations) { known.contains($0) }
    }

    func testFindsFilesOfDeletedApps() throws {
        let hardware = UUID().uuidString
        try make([
            "Preferences/org.example.gone.plist",
            "Preferences/ByHost/org.example.gone.\(hardware).plist",
            "Application Support/org.example.gone",
            "Saved Application State/org.example.gone.savedState",
            "Containers/org.example.gone.ShareExtension",
            // An installed app, its extension, and a group it declares.
            "Caches/com.example.kept",
            "Containers/com.example.kept.ShareExtension",
            "Group Containers/group.com.example.kept.shared",
            // Apple's, a plain name, and an app macOS knows elsewhere.
            "Caches/com.apple.Safari",
            "Application Scripts/243LU875E5.groups.com.apple.podcasts",
            "Application Scripts/group.is.workflow.my.app",
            "Logs/DiagnosticReports/Tool-2026-11-22-124805.000.ips",
            "Application Support/Firefox",
            "Preferences/net.elsewhere.app.plist",
        ])
        let kept = identity("Kept", ["com.example.kept"], groups: ["group.com.example.kept.shared"])
        let groups = find([kept], known: ["net.elsewhere.app"])

        XCTAssertEqual(groups.map(\.id), ["org.example.gone"])
        let group = try XCTUnwrap(groups.first)
        XCTAssertNil(group.doubt)
        XCTAssertEqual(group.items.map(\.url.lastPathComponent), [
            "org.example.gone", "org.example.gone.\(hardware).plist", "org.example.gone.plist",
            "org.example.gone.ShareExtension", "org.example.gone.savedState",
        ], "Sorted by kind, then path: support, preferences (ByHost first), the container, saved state")
        XCTAssertFalse(group.items.contains(where: \.isPartial), "Sure ones start ticked")
    }

    func testDoubtfulGroupsSayWhy() throws {
        try make([
            "Preferences/com.example.retired.plist",
            "Caches/org.tool.cli",
            "Logs/org.tool.cli",
            "Group Containers/ABCDE12345.com.vendor.shared",
            "Group Containers/ZZZZZ99999.Office",
        ])
        let installed = [identity("Kept", ["com.example.kept"]), identity("Vendor", ["com.vendor.main"], team: "ABCDE12345")]
        let groups = Dictionary(uniqueKeysWithValues: find(installed).map { ($0.id, $0) })

        XCTAssertEqual(groups["com.example.retired"]?.doubt, .sameDeveloper("Kept"))
        XCTAssertEqual(groups["org.tool.cli"]?.doubt, .onlyCaches)
        XCTAssertEqual(groups["org.tool.cli"]?.items.count, 2)
        XCTAssertEqual(groups["com.vendor.shared"]?.doubt, .sameDeveloper("Vendor"), "Same team ID")
        XCTAssertNil(groups["ZZZZZ99999.Office"]?.doubt, "No installed app shares its team")
        XCTAssertTrue(groups.values.filter { $0.doubt != nil }.allSatisfy { $0.items.allSatisfy(\.isPartial) }, "Doubtful ones start unticked")
    }

    /// A launch item stays while the program it starts is there, since it may still run.
    func testLaunchItemsCountOnceTheirProgramIsGone() throws {
        try launchItem("LaunchAgents/org.gone.agent.plist", program: home.appendingPathComponent("missing/tool").path)
        try launchItem("LaunchAgents/org.alive.agent.plist", program: "/bin/ls")
        XCTAssertEqual(find([]).map(\.id), ["org.gone.agent"])
    }

    /// An app updated in place, moved, or still known elsewhere hasn't left.
    func testDeparturesIgnoreUpdatesAndMoves() {
        func app(_ path: String, _ id: String?) -> AppInfo {
            AppInfo(url: URL(fileURLWithPath: path), name: (path as NSString).lastPathComponent, bundleID: id, version: nil)
        }
        let before = [app("/Applications/Gone.app", "com.example.gone"), app("/Applications/Moved.app", "com.example.moved"),
                      app("/Applications/Elsewhere.app", "com.example.elsewhere"), app("/Applications/NoID.app", nil)]
        let after = [app("/Applications/Tools/Moved.app", "COM.example.moved")]
        let gone = OrphanFinder.departures(before: before, after: after) { $0 == "com.example.elsewhere" }
        XCTAssertEqual(gone.map(\.name), ["Gone.app"])
    }

    /// A departed app's files are found by name too, and each file shows once, under its name.
    func testDepartedAppsComeFirstWithTheirFiles() throws {
        try make([
            "Application Support/Gone App",
            "Caches/com.example.gone.mac",
            "Preferences/com.example.gone.mac.plist",
            "Preferences/org.other.left.plist",
        ])
        let gone = identity("Gone App", ["com.example.gone.mac"])
        let groups = OrphanFinder.merge(find([]), departed: [gone], installed: [], locations: locations)
        XCTAssertEqual(groups.map(\.id), ["com.example.gone.mac", "org.other.left"])
        XCTAssertEqual(groups.first?.appName, "Gone App")
        XCTAssertEqual(groups.first?.items.map(\.url.lastPathComponent), ["Gone App", "com.example.gone.mac.plist", "com.example.gone.mac"])
        XCTAssertEqual(Set(groups.flatMap(\.items).map(\.url)).count, 4, "No file is listed twice")
    }

    func testOnlyIDsCount() {
        XCTAssertEqual(OrphanFinder.appID(in: "com.example.app.plist", kind: .preferences)?.id, "com.example.app")
        XCTAssertEqual(OrphanFinder.appID(in: "com.example.app.savedState", kind: .savedState)?.id, "com.example.app")
        XCTAssertEqual(OrphanFinder.appID(in: "com.example.app.\(UUID().uuidString).plist", kind: .preferences)?.id, "com.example.app")
        XCTAssertEqual(OrphanFinder.appID(in: "group.com.example.shared", kind: .groupContainers)?.id, "com.example.shared")
        XCTAssertEqual(OrphanFinder.appID(in: "ABCDE12345.com.example.shared", kind: .groupContainers)?.team, "abcde12345")
        XCTAssertNil(OrphanFinder.appID(in: "Firefox", kind: .support))
        XCTAssertNil(OrphanFinder.appID(in: "1.2.3", kind: .caches), "A version, not an ID")
        XCTAssertNil(OrphanFinder.appID(in: "My Notes.v2.backup", kind: .support), "Spaces aren't in IDs")
        XCTAssertNil(OrphanFinder.appID(in: "loginwindow.plist", kind: .preferences))
        XCTAssertNil(OrphanFinder.appID(in: "ax-2026-11-22-124805.000.ips", kind: .caches), "A report, not an ID")
        XCTAssertNil(OrphanFinder.appID(in: "_Users_me_Library_Caches_org.swift.swiftpm_index", kind: .caches))
        XCTAssertEqual(OrphanFinder.appID(in: "243LU875E5.groups.com.apple.podcasts", kind: .scripts)?.id, "com.apple.podcasts")
    }
}

@MainActor
final class OrphansModelTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var suite: String!
    private var admin = FakeAdminRunner()

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyOrphansModel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A suite named by a file path keeps test defaults out of ~/Library/Preferences.
        suite = folder.appendingPathComponent("defaults").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    /// An app removed while Sammy watches is offered once, remembered across launches, and
    /// forgotten once its files are gone.
    func testRemovedAppIsOfferedThenForgotten() async throws {
        let library = folder.appendingPathComponent("Library")
        for path in ["Application Support/Alpha", "Caches/com.example.alpha"] {
            try FileManager.default.createDirectory(at: library.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let alpha = folder.appendingPathComponent("Applications/Alpha.app")
        try FileManager.default.createDirectory(at: alpha.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": "com.example.alpha", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: alpha.appendingPathComponent("Contents/Info.plist"))

        let services = AppsServices(trash: FakeTrash(folder: folder.appendingPathComponent("Trash")), admin: admin, running: FakeRunningApps(), log: RemovalLog(url: nil), hasFullDiskAccess: false, isDryRun: false)
        let locations = LeftoverLocation.standard(home: folder).filter { $0.url.path.hasPrefix(folder.path) }
        let apps = AppsModel(services: services, roots: [folder.appendingPathComponent("Applications")], locations: locations, defaults: defaults)
        let watcher = FakeWatcher()
        let notifier = FakeNotifier()
        let model = OrphansModel(apps: apps, defaults: defaults, watcher: watcher, notifier: notifier) { _ in false }
        XCTAssertEqual(watcher.folders, apps.roots, "Watching starts on its own")

        await model.appsChanged()
        XCTAssertTrue(model.departures.isEmpty, "Nothing left yet")

        try FileManager.default.removeItem(at: alpha)
        await model.appsChanged()
        XCTAssertEqual(model.newDepartures.map(\.identity.name), ["Alpha"])
        XCTAssertEqual(model.departures.first?.fileCount, 2, "Its folder by name and its cache by ID")
        XCTAssertEqual(notifier.notices, ["Alpha: 2"])

        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.groups.first?.appName, "Alpha")
        XCTAssertEqual(model.groups.first?.items.count, 2)
        XCTAssertEqual(model.chosen.count, 2, "The user removed the app, so its files start ticked")

        model.putOff(model.departures)
        XCTAssertTrue(model.newDepartures.isEmpty)
        let relaunched = OrphansModel(apps: apps, defaults: defaults) { _ in false }
        XCTAssertEqual(relaunched.departures.map(\.identity.name), ["Alpha"], "Kept between launches")
        XCTAssertTrue(relaunched.newDepartures.isEmpty)

        await model.remove()
        await model.waitForFinding()
        XCTAssertTrue(model.groups.isEmpty)
        XCTAssertTrue(model.departures.isEmpty, "Nothing left to offer")

        model.watchesForRemovedApps = false
        XCTAssertTrue(watcher.folders.isEmpty, "Turning it off stops watching")
    }

    func testMovesOrphansToTheTrashAndPutsThemBack() async throws {
        let library = folder.appendingPathComponent("Library")
        for path in ["Application Support/org.gone.app", "Caches/com.example.alpha", "Preferences"] {
            try FileManager.default.createDirectory(at: library.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        try Data("x".utf8).write(to: library.appendingPathComponent("Preferences/org.gone.app.plist"))
        let alpha = folder.appendingPathComponent("Applications/Alpha.app/Contents")
        try FileManager.default.createDirectory(at: alpha, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": "com.example.alpha", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: alpha.appendingPathComponent("Info.plist"))

        let services = AppsServices(trash: FakeTrash(folder: folder.appendingPathComponent("Trash")), admin: admin, running: FakeRunningApps(), log: RemovalLog(url: nil), hasFullDiskAccess: false, isDryRun: false)
        let locations = LeftoverLocation.standard(home: folder).filter { $0.url.path.hasPrefix(folder.path) }
        let apps = AppsModel(services: services, roots: [folder.appendingPathComponent("Applications")], locations: locations, defaults: defaults)
        let model = OrphansModel(apps: apps) { _ in false }

        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.groups.map(\.id), ["org.gone.app"], "Alpha's cache isn't an orphan")
        XCTAssertEqual(model.chosen.count, 2)
        XCTAssertNotNil(model.totalSize)

        await model.remove()
        await model.waitForFinding()
        XCTAssertNil(apps.errorMessage)
        XCTAssertTrue(model.groups.isEmpty, "Nothing left once they're in the Trash")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Trash").path).sorted(), ["org.gone.app", "org.gone.app.plist"])
        XCTAssertEqual(apps.removals.map(\.appName), ["Orphaned Files"])
        XCTAssertTrue(admin.calls.isEmpty)

        await apps.putBack(try XCTUnwrap(apps.removals.first))
        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.groups.first?.items.count, 2, "Back where they were")
    }
}
