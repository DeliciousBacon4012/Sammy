import XCTest
@testable import Sammy

/// Erase Now on a folder standing in for the Trash: nothing real is deleted.
@MainActor
final class EraseTests: XCTestCase {
    private var root: URL!
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("erase-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suite = root.appendingPathComponent("defaults").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func model(admin: FakeAdminRunner = FakeAdminRunner()) -> AppsModel {
        let services = AppsServices(trash: FakeTrash(folder: root.appendingPathComponent("Trash")), admin: admin, running: FakeRunningApps(), log: RemovalLog(url: nil), hasFullDiskAccess: true, isDryRun: false)
        return AppsModel(services: services, roots: [], locations: [], defaults: defaults)
    }

    private func file(_ name: String) throws -> URL {
        let url = root.appendingPathComponent("Files/\(name)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        return url
    }

    func testEraseDeletesOnlyThatRemovalFromTheTrash() async throws {
        let apps = model()
        let keep = try file("keep.log")
        await apps.moveToTrash([Leftover(url: keep, kind: .logs)], label: "First", prompt: "")
        let gone = try file("gone.log")
        await apps.moveToTrash([Leftover(url: gone, kind: .logs)], label: "Second", prompt: "")
        let second = try XCTUnwrap(apps.removals.last)
        let trashed = try XCTUnwrap(second.items.first?.trashed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashed))

        await apps.erase(second)
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashed), "Deleted from the Trash")
        XCTAssertEqual(apps.removals.map(\.appName), ["First"], "No longer offered for Put Back")
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(apps.removals.first?.items.first?.trashed)), "The other removal stays in the Trash")
        XCTAssertNil(apps.errorMessage)
    }

    func testNothingOutsideTheTrashIsEverErased() async throws {
        let trash = root.appendingPathComponent("Trash")
        XCTAssertTrue(AppsModel.isInTrash(trash.appendingPathComponent("a.log").path, folder: trash))
        XCTAssertTrue(AppsModel.isInTrash(trash.appendingPathComponent("Folder.app").path, folder: trash))
        XCTAssertFalse(AppsModel.isInTrash(root.appendingPathComponent("Files/a.log").path, folder: trash))
        XCTAssertFalse(AppsModel.isInTrash(trash.appendingPathComponent("../Files/a.log").path, folder: trash))
        XCTAssertFalse(AppsModel.isInTrash(trash.path, folder: trash), "Never the Trash itself")
        XCTAssertFalse(AppsModel.isInTrash("Trash/a.log", folder: trash))

        // A log edited to point outside the Trash leaves the file alone.
        let outside = try file("outside.log")
        let apps = model()
        let forged = Removal(appName: "Forged", date: .now, items: [.init(original: outside.path, trashed: outside.path, byAdmin: false, owner: 501, group: 20)])
        await apps.erase(forged)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    func testAdminItemsShareOnePasswordAndACanceledOneKeepsThem() async throws {
        let admin = FakeAdminRunner()
        let apps = model(admin: admin)
        let trash = root.appendingPathComponent("Trash")
        let item = trash.appendingPathComponent("root.log")
        try Data("x".utf8).write(to: item)
        let removal = Removal(appName: "System Junk", date: .now, items: [.init(original: "/Library/Logs/root.log", trashed: item.path, byAdmin: true, owner: 0, group: 0)])

        admin.answer = .canceled
        await apps.erase(removal)
        XCTAssertEqual(admin.calls.count, 1)
        XCTAssertEqual(admin.calls.first?.steps, [[.eraseFromTrash(path: item.path)]])
        XCTAssertNotNil(apps.errorMessage, "Says what's still in the Trash")
        XCTAssertEqual(AdminCommand.eraseFromTrash(path: item.path).arguments, [["/bin/rm", "-rf", "--", item.path]])
    }
}
