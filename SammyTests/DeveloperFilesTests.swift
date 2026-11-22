import XCTest
@testable import Sammy

@MainActor
final class DeveloperFilesTests: XCTestCase {
    private var home: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("SammyDeveloper-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // A suite named by a file path keeps test defaults out of ~/Library/Preferences.
        suite = home.appendingPathComponent("defaults").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: home)
    }

    private func file(_ path: String) throws {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }

    private func folder(_ path: String) throws {
        try FileManager.default.createDirectory(at: home.appendingPathComponent(path), withIntermediateDirectories: true)
    }

    private func simulatorList(_ devices: [String: [[String: Any]]]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: ["devices": devices]), as: UTF8.self)
    }

    private func devicePath(_ udid: String) -> String {
        home.appendingPathComponent("Library/Developer/CoreSimulator/Devices/\(udid)/data").path
    }

    /// Folders that hold files are listed by tool; empty and missing ones aren't. What's costly
    /// to make again starts unticked.
    func testListsFoldersThatHoldFiles() throws {
        try file("Library/Developer/Xcode/DerivedData/Sammy-abc/Build/x.o")
        try folder("Library/Developer/Xcode/UserData/Previews/Simulator Devices")
        try file("Library/Developer/Xcode/Archives/2026-11-22/Sammy.xcarchive/Info.plist")
        try file("Library/Caches/Homebrew/downloads/x.tar.gz")
        try file(".npm/_cacache/index-v5/x")
        try folder("Library/Developer/CoreSimulator/Caches/Personalization")

        let found = DeveloperFiles.find(home: home, unavailableSimulators: [])
        XCTAssertEqual(found.map(\.title), ["Derived Data", "Archives", "Homebrew", "npm"])
        XCTAssertEqual(found.map(\.kind), [.xcode, .xcode, .packages, .packages])
        XCTAssertEqual(found.filter(\.keepsByDefault).map(\.title), ["Archives"])
    }

    /// Only simulators that can't run are offered, and only folders right inside the simulators'
    /// Devices folder named with their own ID.
    func testReadsUnavailableSimulators() throws {
        let good = "11111111-1111-1111-1111-111111111111"
        let elsewhere = "22222222-2222-2222-2222-222222222222"
        let list = try simulatorList([
            "com.apple.CoreSimulator.SimRuntime.iOS-16-4": [
                ["name": "iPhone 14", "udid": good, "dataPath": devicePath(good), "isAvailable": false],
                ["name": "Elsewhere", "udid": elsewhere, "dataPath": "/Users/someone/Documents/\(elsewhere)/data", "isAvailable": false],
                ["name": "Renamed", "udid": elsewhere, "dataPath": devicePath(good), "isAvailable": false],
                ["name": "Still Fine", "udid": good, "dataPath": devicePath(good), "isAvailable": true],
            ],
            "com.apple.CoreSimulator.SimRuntime.xrOS-1-0": [],
        ])

        let found = DeveloperFiles.unavailableSimulators(fromJSON: "simctl: warning\n" + list, home: home)
        XCTAssertEqual(found.map(\.title), ["iPhone 14 (iOS 16.4)"])
        XCTAssertEqual(found.first?.url.path, home.appendingPathComponent("Library/Developer/CoreSimulator/Devices/\(good)").path)
        XCTAssertEqual(found.first?.kind, .simulators)
        XCTAssertTrue(DeveloperFiles.unavailableSimulators(fromJSON: "not JSON", home: home).isEmpty)
    }

    func testNamesRuntimes() {
        XCTAssertEqual(DeveloperFiles.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-16-4"), "iOS 16.4")
        XCTAssertEqual(DeveloperFiles.runtimeName("com.apple.CoreSimulator.SimRuntime.xrOS-1-0"), "visionOS 1.0")
        XCTAssertEqual(DeveloperFiles.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4"), "iOS 27.2")
        XCTAssertNil(DeveloperFiles.runtimeName("com.apple.CoreSimulator.SimRuntime.unknown"))
    }

    /// Finds, measures, moves the ticked items to the Trash as one removal, and puts them back.
    func testMovesDeveloperFilesToTheTrashAndPutsThemBack() async throws {
        let udid = "33333333-3333-3333-3333-333333333333"
        try file("Library/Developer/Xcode/DerivedData/Sammy-abc/x.o")
        try file("Library/Developer/Xcode/Archives/2026-11-22/Sammy.xcarchive/Info.plist")
        try file("Library/Developer/CoreSimulator/Devices/\(udid)/device.plist")
        let commands = FakeCommands()
        commands.set(.simctl, ["list", "devices", "unavailable", "-j"], try simulatorList([
            "com.apple.CoreSimulator.SimRuntime.iOS-16-4": [["name": "iPhone 14", "udid": udid, "dataPath": devicePath(udid), "isAvailable": false]],
        ]))

        let admin = FakeAdminRunner()
        let running = FakeRunningApps()
        running.running = [DeveloperFilesModel.xcodeID]
        let trash = home.appendingPathComponent("Trash")
        let services = AppsServices(trash: FakeTrash(folder: trash), admin: admin, running: running, log: RemovalLog(url: nil), hasFullDiskAccess: false, isDryRun: false)
        let apps = AppsModel(services: services, roots: [], locations: [], defaults: defaults)
        let model = DeveloperFilesModel(apps: apps, home: home, simulators: commands)

        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.sections.map(\.kind), [.xcode, .simulators])
        XCTAssertEqual(model.items.map(\.title), ["Derived Data", "Archives", "iPhone 14 (iOS 16.4)"])
        XCTAssertEqual(model.chosen.count, 2, "Archives start unticked")
        XCTAssertNotNil(model.totalSize)
        await model.checkXcode()
        XCTAssertTrue(model.xcodeIsOpen)

        await model.remove()
        await model.waitForFinding()
        XCTAssertNil(apps.errorMessage)
        XCTAssertEqual(model.items.map(\.title), ["Archives"], "The simulator still shows in simctl's list, but its folder is gone")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path).sorted(), [udid, "DerivedData"])
        XCTAssertEqual(apps.removals.map(\.appName), ["Developer Files"])
        XCTAssertTrue(admin.calls.isEmpty)

        await apps.putBack(try XCTUnwrap(apps.removals.first))
        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.items.count, 3, "Back where they were")
    }

    /// Without Xcode's simulators, the rest is still listed.
    func testListsWithoutSimulators() async throws {
        try file("Library/Caches/pip/http/x")
        let services = AppsServices(trash: FakeTrash(folder: home.appendingPathComponent("Trash")), admin: FakeAdminRunner(), running: FakeRunningApps(), log: RemovalLog(url: nil), hasFullDiskAccess: false, isDryRun: false)
        let model = DeveloperFilesModel(apps: AppsModel(services: services, roots: [], locations: [], defaults: defaults), home: home, simulators: nil)
        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.items.map(\.title), ["pip"])
        XCTAssertFalse(model.xcodeIsOpen)
    }
}
