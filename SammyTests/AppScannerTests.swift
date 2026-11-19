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
        try? FileManager.default.removeItem(at: folder)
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
        let model = AppsModel(roots: [apps], defaults: defaults)
        await model.refresh()
        await model.waitForSizes()

        XCTAssertEqual(model.shown.map(\.name), ["Alpha", "Beta"])
        XCTAssertNotNil(model.totalSize)
        model.sort = .size
        XCTAssertEqual(model.shown.map(\.name), ["Beta", "Alpha"])
        model.searchText = "sample"
        XCTAssertEqual(model.shown.map(\.name), ["Beta"], "Search covers bundle IDs")

        XCTAssertEqual(AppsModel(roots: [apps], defaults: defaults).sort, .size, "Sort is kept between launches")
    }

    func testDroppingAnAppFromElsewhereListsAndSelectsIt() async throws {
        let apps = folder.appendingPathComponent("Applications")
        try makeApp("Applications/Alpha.app", id: "com.example.alpha", bytes: 1_000)
        let downloaded = try makeApp("Downloads/Gamma.app", id: "com.example.gamma", bytes: 1_000)
        let model = AppsModel(roots: [apps], defaults: defaults)
        await model.refresh()

        XCTAssertFalse(model.open([folder.appendingPathComponent("notes.txt")]))
        XCTAssertTrue(model.open([downloaded]))
        XCTAssertEqual(model.selected?.name, "Gamma")
        await model.refresh()
        XCTAssertEqual(model.shown.map(\.name), ["Alpha", "Gamma"], "A dropped app stays listed after a rescan")
    }
}
