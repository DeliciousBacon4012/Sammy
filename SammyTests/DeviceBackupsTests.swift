import XCTest
@testable import Sammy

/// Device backups from a made-up MobileSync folder.
final class DeviceBackupsTests: XCTestCase {
    private func backup(in root: URL, _ id: String, name: String, type: String, version: String, date: Date, encrypted: Bool, bytes: Int) throws {
        let folder = root.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let info: [String: Any] = ["Device Name": name, "Product Type": type, "Product Version": version, "Last Backup Date": date, "Phone Number": "+1 555 0100", "Serial Number": "XYZ"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: folder.appendingPathComponent("Info.plist"))
        try PropertyListSerialization.data(fromPropertyList: ["IsEncrypted": encrypted], format: .xml, options: 0).write(to: folder.appendingPathComponent("Manifest.plist"))
        try Data(count: bytes).write(to: folder.appendingPathComponent("ab"))
    }

    @MainActor
    func testListsBackupsNewestFirstAndTrashesOne() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("backups-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try backup(in: root, "AAA", name: "Work Phone", type: "iPhone15,2", version: "18.1", date: Date(timeIntervalSince1970: 1_700_000_000), encrypted: true, bytes: 300_000)
        try backup(in: root, "BBB", name: "Work Phone", type: "iPhone15,2", version: "26.1", date: Date(timeIntervalSince1970: 1_760_000_000), encrypted: true, bytes: 500_000)
        try backup(in: root, "CCC", name: "Tablet", type: "iPad13,4", version: "17.0", date: Date(timeIntervalSince1970: 1_650_000_000), encrypted: false, bytes: 100_000)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("not a backup"), withIntermediateDirectories: true)
        let trashFolder = FileManager.default.temporaryDirectory.appendingPathComponent("backups-trash-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: trashFolder) }

        let model = DeviceBackupsModel(root: root, trash: FolderTrash(folder: trashFolder))
        model.read()
        await model.waitUntilRead()
        let backups = try XCTUnwrap(model.backups)
        XCTAssertEqual(backups.map(\.url.lastPathComponent), ["BBB", "AAA", "CCC"])
        XCTAssertEqual(backups.map(\.kind), ["iPhone", "iPhone", "iPad"])
        XCTAssertEqual(backups[0].osVersion, "26.1")
        XCTAssertEqual(backups[0].system, "iOS 26.1")
        XCTAssertEqual(backups[2].system, "iPadOS 17.0")
        XCTAssertTrue(backups[0].isEncrypted)
        XCTAssertFalse(backups[2].isEncrypted)
        XCTAssertEqual(model.older, [backups[1].url], "The older Work Phone backup")
        XCTAssertGreaterThanOrEqual(backups[0].size, 500_000)
        XCTAssertFalse(model.needsAccess)

        model.moveToTrash(backups[1])
        XCTAssertEqual(model.backups?.count, 2)
        XCTAssertTrue(model.older.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backups[1].url.path))
    }

    func testMissingFolderIsEmpty() async {
        let result = await DeviceBackupReader.read(root: URL(fileURLWithPath: "/no/such/backups"))
        XCTAssertTrue(result.backups.isEmpty)
        XCTAssertFalse(result.needsAccess)
    }
}
