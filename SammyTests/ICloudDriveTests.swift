import XCTest
@testable import Sammy

/// Reading iCloud Drive from a made-up Mobile Documents folder, never the real one.
final class ICloudDriveTests: XCTestCase {
    func testNamesTheAppBehindEachFolder() {
        XCTAssertNil(ICloudDriveReader.bundleID(forFolder: "com~apple~CloudDocs"))
        XCTAssertEqual(ICloudDriveReader.bundleID(forFolder: "iCloud~com~apple~Pages"), "com.apple.Pages")
        XCTAssertEqual(ICloudDriveReader.bundleID(forFolder: "57T9237FN3~net~whatsapp~WhatsApp"), "net.whatsapp.WhatsApp")
        XCTAssertEqual(ICloudDriveReader.bundleID(forFolder: "com~apple~Numbers"), "com.apple.Numbers")
    }

    func testReadsContainersFilesAndWhatsOnlyInICloud() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mobile-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        func write(_ path: String, _ bytes: Int, modified: Date? = nil) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: bytes).write(to: url)
            if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        }
        let old = Date(timeIntervalSince1970: 1_500_000_000)
        try write("com~apple~CloudDocs/Taxes/2019.pdf", 300_000, modified: old)
        try write("com~apple~CloudDocs/Movie only.mov", 900_000)
        try write("com~apple~CloudDocs/.DS_Store", 6_000)
        try write("com~apple~CloudDocs/Report.pages/Index.zip", 50_000)
        try write("com~apple~CloudDocs/Report.pages/Preview.jpg", 20_000)
        try write("57T9237FN3~net~whatsapp~WhatsApp/Accounts/backup.bin", 2_000_000)
        try write("iCloud~com~example~Notes/Documents/note.txt", 10)

        // Files with "only" in their name stand for ones not downloaded.
        let drive = await ICloudDriveReader.read(root: root) { url, _ in url.lastPathComponent.contains("only") ? .cloudOnly : .downloaded }
        XCTAssertEqual(drive.containers.map(\.bundleID), ["net.whatsapp.WhatsApp", nil, "com.example.Notes"])
        let icloudDrive = try XCTUnwrap(drive.containers.first { $0.isDrive })
        XCTAssertEqual(icloudDrive.fileCount, 3, "Two files and a package, without .DS_Store")
        XCTAssertEqual(icloudDrive.size, 300_000 + 900_000 + 70_000)
        XCTAssertEqual(drive.size, drive.containers.map(\.size).reduce(0, +))
        XCTAssertEqual(drive.files.first { $0.name == "Movie only.mov" }?.status, .cloudOnly)
        XCTAssertEqual(drive.files.first { $0.name == "Report.pages" }?.size, 70_000)
        XCTAssertEqual(drive.biggest(2).map(\.name), ["backup.bin", "Movie only.mov"])
        XCTAssertEqual(drive.oldest(1).map(\.name), ["2019.pdf"])
        XCTAssertEqual(drive.unreadable, 0)

        let missing = await ICloudDriveReader.read(root: root.appendingPathComponent("none"))
        XCTAssertEqual(missing.unreadable, 1)
        XCTAssertTrue(missing.containers.isEmpty)
    }

    private final class RecordingFiles: ICloudFileActing, @unchecked Sendable {
        var removed: [String] = []
        var downloaded: [String] = []
        func removeDownload(_ url: URL) throws { removed.append(url.lastPathComponent) }
        func download(_ url: URL) throws { downloaded.append(url.lastPathComponent) }
    }

    /// Free Up Space lists files on this Mac not opened for the chosen time, biggest first,
    /// and removes only the ticked downloads.
    @MainActor
    func testFreeUpSpaceRemovesOnlyTickedDownloadsNotOpenedLately() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mobile-\(UUID().uuidString)")
        let drive = root.appendingPathComponent("com~apple~CloudDocs")
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        let suite = root.appendingPathComponent("defaults").path
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let now = Date()
        let old = now.addingTimeInterval(-200 * 86_400)
        for (name, bytes, modified) in [("old.mov", 400_000, old), ("small.txt", 50_000, old), ("opened.mov", 300_000, old), ("new.mov", 500_000, now), ("cloud only.zip", 100_000, old)] {
            let url = drive.appendingPathComponent(name)
            try Data(count: bytes).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
        let files = RecordingFiles()
        let model = ICloudDriveModel(
            root: root, status: { url, _ in url.lastPathComponent.contains("only") ? .cloudOnly : .downloaded },
            files: files, trash: FolderTrash(folder: root.appendingPathComponent("Trash")), defaults: defaults,
            lastOpened: { $0.lastPathComponent == "opened.mov" ? now.addingTimeInterval(-5 * 86_400) : nil }, now: { now })
        XCTAssertEqual(model.freeUpAge, 90, "Three months at first")
        model.read()
        await model.waitUntilRead()

        XCTAssertEqual(model.freeUpCandidates.map(\.name), ["old.mov", "small.txt"], "Not opened lately, on this Mac, biggest first")
        XCTAssertEqual(model.freeUpChosen.count, 2, "All ticked")
        model.freeUpChosen.remove(model.freeUpCandidates[1].url)
        await model.freeUpSpace()
        XCTAssertEqual(files.removed, ["old.mov"])
        XCTAssertGreaterThan(model.freed, 0)
        XCTAssertEqual(model.freeUpCandidates.map(\.name), ["small.txt"], "Its download is gone; it stays in iCloud")

        model.freeUpAge = 365
        XCTAssertTrue(model.freeUpCandidates.isEmpty, "Changed 200 days ago is within a year")
        XCTAssertEqual(defaults.integer(forKey: ICloudDriveModel.freeUpAgeKey), 365, "Kept for next time")
    }

    @MainActor
    func testModelRemovesDownloadsAndTrashes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mobile-\(UUID().uuidString)")
        let drive = root.appendingPathComponent("com~apple~CloudDocs")
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try Data(count: 400_000).write(to: drive.appendingPathComponent("big.mov"))
        try Data(count: 100_000).write(to: drive.appendingPathComponent("cloud only.zip"))
        let trashFolder = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-trash-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: trashFolder) }
        let files = RecordingFiles()

        let model = ICloudDriveModel(root: root, status: { url, _ in url.lastPathComponent.contains("only") ? .cloudOnly : .downloaded }, files: files, trash: FolderTrash(folder: trashFolder))
        model.read()
        await model.waitUntilRead()
        let container = try XCTUnwrap(model.drive?.containers.first)
        XCTAssertEqual(model.name(of: container), "iCloud Drive")
        let big = try XCTUnwrap(model.drive?.files.first { $0.name == "big.mov" })
        let cloud = try XCTUnwrap(model.drive?.files.first { $0.name == "cloud only.zip" })
        XCTAssertEqual(model.status(of: cloud), .cloudOnly)

        model.removeDownload(big)
        XCTAssertEqual(model.status(of: big), .cloudOnly)
        model.download(cloud)
        XCTAssertEqual(model.status(of: cloud), .downloaded)
        XCTAssertEqual(model.onMac, container.onMac - big.onMac + cloud.size - cloud.onMac)
        XCTAssertEqual(model.onMac(container), model.onMac)
        XCTAssertEqual(files.removed, ["big.mov"])
        XCTAssertEqual(files.downloaded, ["cloud only.zip"])

        model.moveToTrash(big)
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: big.url.path))
        XCTAssertEqual(model.drive?.files.map(\.name), ["cloud only.zip"])
        XCTAssertEqual(model.drive?.containers.first?.size, container.size - big.size)
        XCTAssertEqual(model.drive?.containers.first?.fileCount, 1)
    }

    func testFindsExactDuplicates() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dupes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        func file(_ name: String, _ text: String) throws -> ICloudFile {
            let url = folder.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            return ICloudFile(url: url, size: Int64(text.utf8.count), onMac: 4096, modified: nil, status: .downloaded, container: "c")
        }
        let files = [
            try file("a.txt", "same words"), try file("a copy.txt", "same words"),
            try file("b.txt", "other text"), // Same size, different contents.
            try file("big1.bin", String(repeating: "x", count: 100)), try file("big2.bin", String(repeating: "x", count: 100)), try file("big3.bin", String(repeating: "x", count: 100)),
            try file("empty1", ""), try file("empty2", ""),
        ]
        let groups = await ICloudDriveReader.duplicates(in: files)
        XCTAssertEqual(groups.map { $0.map(\.name) }, [["big1.bin", "big2.bin", "big3.bin"], ["a copy.txt", "a.txt"]])
    }

    func testTheICloudGuideOpensSettingsAndShowsForItsSearches() {
        XCTAssertEqual(ICloudSyncing.settings.scheme, "x-apple.systempreferences")
        XCTAssertTrue(ICloudSyncing.matches(""))
        XCTAssertTrue(ICloudSyncing.matches("iCloud"))
        XCTAssertTrue(ICloudSyncing.matches("advanced data"))
        XCTAssertFalse(ICloudSyncing.matches("Dock"))
    }
}
