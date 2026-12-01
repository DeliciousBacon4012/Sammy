import XCTest
@testable import Sammy

final class AppScannerTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyApps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A minimal app bundle: an Info.plist with a bundle ID and version, and a file of `bytes`.
    @discardableResult
    private func makeApp(_ path: String, id: String, version: String = "1.0", bytes: Int = 10_000) throws -> URL {
        let app = folder.appendingPathComponent(path)
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        try Data(count: bytes).write(to: contents.appendingPathComponent("MacOS/binary"))
        return app
    }

    func testFindsAppsAndAppsOneFolderDown() throws {
        try makeApp("Zebra.app", id: "com.example.zebra", version: "2.1")
        try makeApp("Vendor/Helper Tool.app", id: "com.vendor.helper")
        try makeApp("Vendor/Deeper/Too Deep.app", id: "com.vendor.deep")
        try Data("not an app".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("Link.app"), withDestinationURL: folder.appendingPathComponent("Zebra.app"))

        let apps = AppScanner.scan([folder])
        XCTAssertEqual(apps.map(\.name), ["Helper Tool", "Zebra"], "Sorted by name; links and deeper folders skipped")
        XCTAssertEqual(apps.last?.bundleID, "com.example.zebra")
        XCTAssertEqual(apps.last?.version, "2.1")
        XCTAssertFalse(apps.last!.isApple)
    }

    func testSafariWebAppsAreNotApples() {
        let url = URL(fileURLWithPath: "/Applications/x.app")
        XCTAssertTrue(AppInfo(url: url, name: "Pages", bundleID: "com.apple.iWork.Pages", version: nil).isApple)
        XCTAssertFalse(AppInfo(url: url, name: "Discord", bundleID: "com.apple.Safari.WebApp.A9CE0513", version: nil).isApple)
        XCTAssertFalse(AppInfo(url: url, name: "Odd", bundleID: nil, version: nil).isApple)
    }

    func testSizeCountsEverythingInside() throws {
        let small = try makeApp("Small.app", id: "com.example.small", bytes: 1_000)
        let big = try makeApp("Big.app", id: "com.example.big", bytes: 2_000_000)
        XCTAssertGreaterThan(AppScanner.size(of: big), AppScanner.size(of: small))
        XCTAssertGreaterThanOrEqual(AppScanner.size(of: big), 2_000_000)
    }
}

@MainActor
final class AppsModelTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyAppsModel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A suite named by a file path keeps test defaults out of ~/Library/Preferences.
        suite = folder.appendingPathComponent("defaults").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent("Library/LaunchAgents").path)
        try? FileManager.default.removeItem(at: folder)
    }

    private var admin = FakeAdminRunner()
    private var running = FakeRunningApps()

    /// Fakes for everything that could touch the Mac; the Trash is a folder in the test's folder.
    private var services: AppsServices {
        AppsServices(trash: FakeTrash(folder: folder.appendingPathComponent("Trash")), admin: admin, running: running, log: RemovalLog(url: nil), hasFullDiskAccess: false, isDryRun: false)
    }

    /// Alpha with a cache, a preferences file, and a launch agent in a folder the user can't change.
    private func makeAlphaWithLeftovers() throws -> AppsModel {
        try makeApp("Applications/Alpha.app", id: "com.example.alpha", bytes: 1_000)
        let library = folder.appendingPathComponent("Library")
        for path in ["Caches/com.example.alpha", "Preferences", "LaunchAgents", "Containers/com.example.alpha"] {
            try FileManager.default.createDirectory(at: library.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        try Data("x".utf8).write(to: library.appendingPathComponent("Preferences/com.example.alpha.plist"))
        try Data("x".utf8).write(to: library.appendingPathComponent("LaunchAgents/com.example.alpha.agent.plist"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: library.appendingPathComponent("LaunchAgents").path)
        let locations = LeftoverLocation.standard(home: folder).filter { $0.url.path.hasPrefix(folder.path) }
        return AppsModel(services: services, roots: [folder.appendingPathComponent("Applications")], locations: locations, defaults: defaults)
    }

    func testFindsAndMovesLeftoversToTheTrash() async throws {
        let model = try makeAlphaWithLeftovers()
        running.running = ["com.example.alpha"]
        await model.refresh()
        model.selection = model.apps.first?.id
        await model.waitForLeftovers()

        XCTAssertEqual(model.leftovers.map(\.url.lastPathComponent), ["Alpha.app", "com.example.alpha.plist", "com.example.alpha", "com.example.alpha", "com.example.alpha.agent.plist"])
        let container = try XCTUnwrap(model.leftovers.first { $0.kind == .containers })
        XCTAssertNotNil(model.unavailableReason(container), "Containers need Full Disk Access")
        XCTAssertFalse(model.chosen.contains(container.url), "So they start unticked")
        XCTAssertEqual(model.leftovers.filter(\.needsAdmin).map(\.kind), [.launchAgents])
        XCTAssertTrue(model.selectedIsRunning)

        await model.remove()
        XCTAssertEqual(running.quitRequests, ["com.example.alpha"], "An open app is quit first")
        XCTAssertNil(model.errorMessage)
        XCTAssertTrue(model.apps.isEmpty, "The app moved to the Trash")
        XCTAssertNil(model.selection)
        let trash = folder.appendingPathComponent("Trash")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path).sorted(), ["Alpha.app", "com.example.alpha", "com.example.alpha.plist"])

        // The launch agent went to the administrator, as one step, into the Trash.
        let steps = try XCTUnwrap(admin.calls.first?.steps)
        guard case .moveToTrash(let path, let destination, let user) = steps.first?.first else { return XCTFail("Expected a move to the Trash") }
        XCTAssertTrue(path.hasSuffix("LaunchAgents/com.example.alpha.agent.plist"))
        XCTAssertEqual(destination, trash.appendingPathComponent("com.example.alpha.agent.plist").path)
        XCTAssertEqual(user, Int(getuid()))
        XCTAssertEqual(model.removals.first?.items.count, 4)

        // Put Back moves everything back, asking the administrator for the agent.
        await model.putBack(try XCTUnwrap(model.removals.first))
        XCTAssertEqual(model.apps.map(\.name), ["Alpha"])
        XCTAssertEqual(model.selected?.name, "Alpha", "The app that came back is selected")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Library/Preferences/com.example.alpha.plist").path))
        guard case .putBack = admin.calls.last?.steps.first?.first else { return XCTFail("Expected a put back") }
        XCTAssertTrue(model.removals.isEmpty)
    }

    /// The inspector groups an app's files by kind, and Clear Logs and Caches moves only the
    /// cache to the Trash, leaving the app and its settings.
    func testClearsLogsAndCaches() async throws {
        let model = try makeAlphaWithLeftovers()
        await model.refresh()
        model.selection = model.apps.first?.id
        await model.waitForLeftovers()
        XCTAssertEqual(model.leftoverGroups.map(\.kind), [.app, .preferences, .caches, .containers, .launchAgents])
        XCTAssertEqual(model.clearable.map(\.kind), [.caches])

        await model.clearLogsAndCaches()
        await model.waitForLeftovers()
        XCTAssertTrue(admin.calls.isEmpty, "A cache needs no password")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Trash").path), ["com.example.alpha"])
        XCTAssertEqual(model.apps.map(\.name), ["Alpha"])
        XCTAssertFalse(model.leftovers.contains { $0.kind == .caches })
        XCTAssertTrue(model.leftovers.contains { $0.kind == .preferences })
        XCTAssertEqual(model.removals.first?.items.count, 1, "It can be put back")
    }

    func testCanceledPasswordStillMovesTheRest() async throws {
        let model = try makeAlphaWithLeftovers()
        admin.answer = .canceled
        await model.refresh()
        model.selection = model.apps.first?.id
        await model.waitForLeftovers()

        await model.remove()
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.removals.first?.items.count, 3, "Everything but the launch agent moved")
        XCTAssertFalse(model.removals.first?.items.contains(where: \.byAdmin) ?? true)
    }

    func testAnAppThatWontQuitIsLeftAlone() async throws {
        let model = try makeAlphaWithLeftovers()
        running.running = ["com.example.alpha"]
        running.quits = false
        await model.refresh()
        model.selection = model.apps.first?.id
        await model.waitForLeftovers()

        await model.remove()
        XCTAssertNotNil(model.errorMessage)
        XCTAssertTrue(model.removals.isEmpty)
        XCTAssertEqual(model.apps.count, 1)
    }

    func testHidingApplesAppsIsKept() async throws {
        let apps = folder.appendingPathComponent("Applications")
        try makeApp("Applications/Alpha.app", id: "com.example.alpha", bytes: 1_000)
        try makeApp("Applications/Pages.app", id: "com.apple.iWork.Pages", bytes: 1_000)
        let model = AppsModel(services: services, roots: [apps], locations: [], defaults: defaults)
        await model.refresh()
        model.selection = model.apps.first { $0.name == "Pages" }?.id

        model.showsAppleApps = false
        XCTAssertEqual(model.shown.map(\.name), ["Alpha"])
        XCTAssertNil(model.selection, "A hidden app isn't left selected")
        XCTAssertFalse(AppsModel(services: services, roots: [apps], locations: [], defaults: defaults).showsAppleApps)
    }

    func testForgettingRemovalsLeavesTheTrashAlone() async throws {
        let model = try makeAlphaWithLeftovers()
        await model.refresh()
        model.selection = model.apps.first?.id
        await model.waitForLeftovers()
        await model.remove()
        XCTAssertEqual(model.removals.count, 1)

        await model.forgetRemovals()
        XCTAssertTrue(model.removals.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Trash/Alpha.app").path))
    }

    func testOnlySearchedFoldersGoToTheAdministrator() {
        let roots = [URL(fileURLWithPath: "/Library/Caches")]
        XCTAssertTrue(AppsModel.isSafeToMove(Leftover(url: URL(fileURLWithPath: "/Library/Caches/com.example.app"), kind: .caches), roots: roots))
        XCTAssertFalse(AppsModel.isSafeToMove(Leftover(url: URL(fileURLWithPath: "/Library/Caches/../Keychains/x"), kind: .caches), roots: roots))
        XCTAssertFalse(AppsModel.isSafeToMove(Leftover(url: URL(fileURLWithPath: "/Library/Keychains/x"), kind: .caches), roots: roots))
        XCTAssertFalse(AppsModel.isSafeToMove(Leftover(url: URL(fileURLWithPath: "/Applications"), kind: .app), roots: roots))
        XCTAssertTrue(AppsModel.isSafeToMove(Leftover(url: URL(fileURLWithPath: "/Applications/Alpha.app"), kind: .app), roots: roots))
    }

    @discardableResult
    private func makeApp(_ path: String, id: String, bytes: Int) throws -> URL {
        let app = folder.appendingPathComponent(path)
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        try Data(count: bytes).write(to: contents.appendingPathComponent("MacOS/binary"))
        return app
    }

    func testSearchSortAndSizes() async throws {
        let apps = folder.appendingPathComponent("Applications")
        try makeApp("Applications/Alpha.app", id: "com.example.alpha", bytes: 1_000)
        try makeApp("Applications/Beta.app", id: "org.sample.beta", bytes: 3_000_000)
        let model = AppsModel(services: services, roots: [apps], locations: [], defaults: defaults)
        await model.refresh()
        await model.waitForSizes()

        XCTAssertEqual(model.shown.map(\.name), ["Alpha", "Beta"])
        XCTAssertNotNil(model.totalSize)
        model.sort = .size
        XCTAssertEqual(model.shown.map(\.name), ["Beta", "Alpha"])
        model.searchText = "sample"
        XCTAssertEqual(model.shown.map(\.name), ["Beta"], "Search covers bundle IDs")

        XCTAssertEqual(AppsModel(services: services, roots: [apps], locations: [], defaults: defaults).sort, .size, "Sort is kept between launches")
    }

    func testDroppingAnAppFromElsewhereListsAndSelectsIt() async throws {
        let apps = folder.appendingPathComponent("Applications")
        try makeApp("Applications/Alpha.app", id: "com.example.alpha", bytes: 1_000)
        let downloaded = try makeApp("Downloads/Gamma.app", id: "com.example.gamma", bytes: 1_000)
        let model = AppsModel(services: services, roots: [apps], locations: [], defaults: defaults)
        await model.refresh()

        XCTAssertFalse(model.open([folder.appendingPathComponent("notes.txt")]))
        XCTAssertTrue(model.open([downloaded]))
        XCTAssertEqual(model.selected?.name, "Gamma")
        await model.refresh()
        XCTAssertEqual(model.shown.map(\.name), ["Alpha", "Gamma"], "A dropped app stays listed after a rescan")
    }
}
