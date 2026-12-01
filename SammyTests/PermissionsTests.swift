import SQLite3
import XCTest
@testable import Sammy

@MainActor
final class PermissionsTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyTCC-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Both databases are read, by the columns Sammy needs; waiting answers and unknown
    /// permissions are left out.
    func testReadsBothDatabases() async throws {
        let user = try makeDatabase("user.db", rows: [
            ("kTCCServiceCamera", "com.example.Meet", 0, 2, 1_790_000_000, "UNUSED"),
            ("kTCCServiceMicrophone", "com.example.Meet", 0, 0, 1_790_000_000, "UNUSED"),
            ("kTCCServicePhotos", "com.example.Editor", 0, 3, 0, "UNUSED"),
            ("kTCCServiceAppleEvents", "com.example.Script", 0, 2, 1_790_000_000, "com.apple.finder"),
            ("kTCCServiceContacts", "com.example.Waiting", 0, 1, 1_790_000_000, "UNUSED"),
            ("kTCCServiceSomethingNew", "com.example.Meet", 0, 2, 1_790_000_000, "UNUSED"),
        ])
        let system = try makeDatabase("system.db", rows: [
            ("kTCCServiceScreenCapture", "com.example.Meet", 0, 2, 1_790_000_000, "UNUSED"),
            ("kTCCServiceSystemPolicyAllFiles", "/usr/local/bin/backup", 1, 2, 1_790_000_000, "UNUSED"),
        ])
        let read = await PermissionsReader(databases: [user, system]).read()
        let grants = try XCTUnwrap(read)
        XCTAssertEqual(grants.count, 6)

        let camera = try XCTUnwrap(grants.first { $0.permission == .camera })
        XCTAssertTrue(camera.isAllowed)
        XCTAssertEqual(camera.changed, Date(timeIntervalSince1970: 1_790_000_000))
        XCTAssertNil(camera.target)
        XCTAssertFalse(try XCTUnwrap(grants.first { $0.permission == .microphone }).isAllowed)
        let photos = try XCTUnwrap(grants.first { $0.permission == .photos })
        XCTAssertTrue(photos.isAllowed)
        XCTAssertTrue(photos.isLimited)
        XCTAssertNil(photos.changed)
        XCTAssertEqual(grants.first { $0.permission == .automation }?.target, "com.apple.finder")
        let tool = try XCTUnwrap(grants.first { $0.permission == .fullDiskAccess })
        XCTAssertTrue(tool.isPath)
        XCTAssertFalse(tool.canReset, "tccutil needs a bundle ID")
        XCTAssertTrue(camera.canReset)

        // macOS 27 has no database for the user; the Mac's is enough.
        let macOnly = await PermissionsReader(databases: [folder.appendingPathComponent("none/TCC.db"), system]).read()
        let systemOnly = await PermissionsReader(databases: [system]).read()
        XCTAssertNotNil(macOnly)
        XCTAssertEqual(macOnly?.count, systemOnly?.count)

        // Without Full Disk Access no database can be opened, and the whole read says so.
        let locked = await PermissionsReader(databases: [folder.appendingPathComponent("none/TCC.db"), folder.appendingPathComponent("gone/TCC.db")]).read()
        XCTAssertNil(locked)
    }

    /// Reset runs tccutil with the service's short name; a dry run, or a path, runs nothing.
    func testResets() async {
        let grant = PermissionGrant(permission: .screenRecording, client: "com.example.Meet", isPath: false, isAllowed: true, isLimited: false, changed: nil, target: nil)
        let commands = FakeCommands()
        commands.set(.tccutil, ["reset", "ScreenCapture", "com.example.Meet"], "Successfully reset ScreenCapture approval status for com.example.Meet")
        let worked = await PermissionReset(commands: commands, isDryRun: false).reset(grant)
        XCTAssertTrue(worked)
        XCTAssertEqual(commands.runs, [["reset", "ScreenCapture", "com.example.Meet"]])

        let refused = FakeCommands()
        refused.set(.tccutil, ["reset", "ScreenCapture", "com.example.Meet"], status: 70, "tccutil: Failed to reset ScreenCapture")
        let failed = await PermissionReset(commands: refused, isDryRun: false).reset(grant)
        XCTAssertFalse(failed)

        let quiet = FakeCommands()
        let dryRun = await PermissionReset(commands: quiet, isDryRun: true).reset(grant)
        XCTAssertTrue(dryRun)
        let path = PermissionGrant(permission: .fullDiskAccess, client: "/usr/local/bin/backup", isPath: true, isAllowed: true, isLimited: false, changed: nil, target: nil)
        let pathReset = await PermissionReset(commands: quiet, isDryRun: false).reset(path)
        XCTAssertFalse(pathReset)
        XCTAssertTrue(quiet.runs.isEmpty)
        XCTAssertEqual(Permission.fullDiskAccess.serviceName, "SystemPolicyAllFiles")
    }

    /// The list by permission, allowed first; a dry run's reset drops the row, a live one that
    /// fails says so, and no access shows as such.
    func testModel() async throws {
        let user = try makeDatabase("user.db", rows: [
            ("kTCCServiceCamera", "com.example.A", 0, 0, 1_790_000_000, "UNUSED"),
            ("kTCCServiceCamera", "com.example.B", 0, 2, 1_790_000_000, "UNUSED"),
        ])
        let system = try makeDatabase("system.db", rows: [
            ("kTCCServiceSystemPolicyAllFiles", "com.example.A", 0, 2, 1_790_000_000, "UNUSED"),
        ])
        let model = PermissionsModel(reader: PermissionsReader(databases: [user, system]), resetter: PermissionReset(commands: FakeCommands(), isDryRun: true))
        await model.read()
        XCTAssertFalse(model.needsAccess)
        XCTAssertEqual(model.sections.map(\.permission), [.fullDiskAccess, .camera], "Most powerful first")
        XCTAssertEqual(model.sections[1].grants.map(\.client), ["com.example.B", "com.example.A"], "Allowed first")
        XCTAssertEqual(model.name(of: model.sections[1].grants[0]), "com.example.B", "An app that's gone shows its bundle ID")
        XCTAssertEqual(model.appCount, 2)
        XCTAssertEqual(model.allowedCount, 2)
        XCTAssertEqual(model.grants(for: "com.example.A").map(\.permission), [.fullDiskAccess, .camera], "The inspector's list, in the same order")
        XCTAssertTrue(model.grants(for: "com.example.C").isEmpty)
        await model.reset(model.sections[1].grants[0])
        XCTAssertEqual(model.grants.count, 2)
        XCTAssertNil(model.errorMessage)

        let live = PermissionsModel(reader: PermissionsReader(databases: [user, system]), resetter: PermissionReset(commands: FakeCommands(), isDryRun: false))
        await live.read()
        await live.reset(try XCTUnwrap(live.grants.first))
        XCTAssertNotNil(live.errorMessage, "tccutil had no answer")

        let locked = PermissionsModel(reader: PermissionsReader(databases: [folder.appendingPathComponent("none/TCC.db")]), resetter: PermissionReset(commands: FakeCommands(), isDryRun: true))
        await locked.read()
        XCTAssertTrue(locked.needsAccess)
        XCTAssertTrue(locked.hasRead)
    }

    // MARK: - Helpers

    /// A permission database shaped like macOS's, with the columns that matter and a few others.
    private func makeDatabase(_ name: String, rows: [(String, String, Int, Int, Int, String)]) throws -> URL {
        let url = folder.appendingPathComponent(name)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        let values = rows.map { "('\($0.0)', '\($0.1)', \($0.2), \($0.3), 4, 1, NULL, \($0.4), '\($0.5)')" }
        let sql = """
            CREATE TABLE access (service TEXT NOT NULL, client TEXT NOT NULL, client_type INTEGER NOT NULL, auth_value INTEGER NOT NULL, auth_reason INTEGER NOT NULL, auth_version INTEGER NOT NULL, csreq BLOB, last_modified INTEGER NOT NULL, indirect_object_identifier TEXT NOT NULL DEFAULT 'UNUSED');
            INSERT INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, last_modified, indirect_object_identifier) VALUES \(values.joined(separator: ", "));
            """
        XCTAssertEqual(sqlite3_exec(database, sql, nil, nil, nil), SQLITE_OK)
        return url
    }
}
