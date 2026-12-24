import XCTest
@testable import Sammy

/// Large & Old Files on a made-up home folder.
@MainActor
final class LargeFilesTests: XCTestCase {
    private var home: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("SammyLarge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // A suite named by a file path keeps test defaults out of ~/Library/Preferences.
        suite = home.appendingPathComponent("defaults").path
        defaults = UserDefaults(suiteName: suite)
        defaults.set(1_000_000, forKey: AppPreference.largeFileSize)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: home)
    }

    /// A file of `bytes` that takes that much space on disk.
    private func file(_ path: String, bytes: Int = 2_000_000, modified: Date? = nil) throws {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: url)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
    }

    private func model(fullDiskAccess: Bool = true, saved: SavedList<LargeFilesModel.Found> = SavedList(url: nil)) -> (LargeFilesModel, AppsModel, URL) {
        let trash = home.appendingPathComponent("Trash")
        let services = AppsServices(trash: FakeTrash(folder: trash), admin: FakeAdminRunner(), running: FakeRunningApps(), log: RemovalLog(url: nil), hasFullDiskAccess: fullDiskAccess, isDryRun: false)
        let apps = AppsModel(services: services, roots: [], locations: [], defaults: defaults)
        return (LargeFilesModel(apps: apps, home: home, defaults: defaults, saved: saved), apps, trash)
    }

    func testListsBigFilesByKindAndLeavesOutLibraryHiddenFilesBundlesAndSmallOnes() async throws {
        try file("Movies/Trip.mov", bytes: 3_000_000)
        try file("Archive/Old.zip")
        try file("Notes.txt", bytes: 100)
        try file("Library/Caches/huge.dmg")
        try file(".hidden/secret.mov")
        try file("Library Copy.app/Contents/Resources/big.bin")
        let (model, _, _) = model()
        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.files.map(\.url.lastPathComponent), ["Trip.mov", "Old.zip"])
        XCTAssertEqual(model.sections.map(\.kind), [.videos, .archives])
        XCTAssertTrue(model.chosen.isEmpty, "The user's own files never start ticked")
        XCTAssertGreaterThan(model.tally.files, 3)
    }

    func testWithoutFullDiskAccessTheGuardedFoldersArentRead() async throws {
        try file("Desktop/Clip.mov")
        try file("Movies/Trip.mov")
        let (model, _, _) = model(fullDiskAccess: false)
        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.files.map(\.url.lastPathComponent), ["Trip.mov"])
    }

    func testOldFilesAreThoseNotUsedForTheChosenAge() async throws {
        try file("Movies/Old.mov", modified: .now.addingTimeInterval(-400 * 86_400))
        try file("Movies/New.mov")
        let (model, _, _) = model()
        model.find()
        await model.waitForFinding()
        model.showsOnlyOld = true
        XCTAssertEqual(model.sections.flatMap(\.files).map(\.url.lastPathComponent), ["Old.mov"])
        defaults.set(730, forKey: AppPreference.oldFileAge)
        XCTAssertTrue(model.sections.isEmpty, "Not old enough for two years")
    }

    func testMovesTickedFilesToTheTrashAsOneRemoval() async throws {
        try file("Movies/Trip.mov")
        try file("Movies/Keep.mov")
        let (model, apps, trash) = model()
        model.find()
        await model.waitForFinding()
        model.chosen = Set(model.files.filter { $0.url.lastPathComponent == "Trip.mov" }.map(\.url))
        await model.remove()
        XCTAssertNil(apps.errorMessage)
        XCTAssertEqual(model.files.map(\.url.lastPathComponent), ["Keep.mov"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), ["Trip.mov"])
        XCTAssertEqual(apps.removals.map(\.appName), ["Large & Old Files"])
    }

    /// Coming back to the page, or opening Sammy again, shows the last list instead of looking
    /// again. Asking for smaller files does look again.
    func testTheListIsKeptAndThereAfterALaunch() async throws {
        try file("Movies/Big.mov", bytes: 5_000_000)
        try file("Movies/Gone.mov", bytes: 4_000_000)
        try file("Movies/Small.mov", bytes: 1_500_000)
        let saved = SavedList<LargeFilesModel.Found>(url: home.appendingPathComponent("Saved/large.json"))
        let (first, _, _) = model(saved: saved)
        await first.load()
        await first.waitForFinding()
        XCTAssertEqual(first.files.count, 3)
        first.findIfNeeded()
        XCTAssertFalse(first.isFinding, "Nothing changed, so there's nothing to look for")

        first.find()
        XCTAssertEqual(first.files.count, 3, "The last list stays while it looks again")
        first.stop()
        await first.waitForFinding()
        XCTAssertFalse(first.wasStopped, "Stopping keeps the last whole list")
        await first.finishSaving()
        try FileManager.default.removeItem(at: home.appendingPathComponent("Movies/Gone.mov"))

        let (next, _, _) = model(saved: saved)
        await next.load()
        XCTAssertFalse(next.isFinding)
        XCTAssertEqual(next.files.map(\.url.lastPathComponent), ["Big.mov", "Small.mov"])
        XCTAssertNotNil(next.found?.date)

        defaults.set(3_000_000, forKey: AppPreference.largeFileSize)
        next.findIfNeeded()
        XCTAssertFalse(next.isFinding)
        XCTAssertEqual(next.files.map(\.url.lastPathComponent), ["Big.mov"])
        defaults.set(1_000_000, forKey: AppPreference.largeFileSize)
        next.findIfNeeded()
        XCTAssertTrue(next.isFinding)
        await next.waitForFinding()
        XCTAssertEqual(next.files.count, 2)
    }

    func testPlansAndKinds() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let (roots, options) = LargeFiles.plan(.wholeDisk, home: home, readsProtected: false, smallest: 5)
        XCTAssertEqual(roots, [VolumeWalker.startupData])
        XCTAssertTrue(options.skipped.contains("/System/Volumes/Data/Users/someone/Desktop"))
        XCTAssertTrue(options.skipped.contains("/System/Volumes/Data/Users/someone/Library/Mobile Documents"))
        XCTAssertTrue(options.skipped.contains("/System/Volumes/Data/Volumes"))
        XCTAssertFalse(options.entersPackages)
        XCTAssertTrue(options.skipsHidden)
        XCTAssertEqual(options.smallest, 5)
        let withAccess = LargeFiles.plan(.wholeDisk, home: home, readsProtected: true, smallest: 5).options
        XCTAssertFalse(withAccess.skipped.contains("/System/Volumes/Data/Users/someone/Desktop"))
        XCTAssertTrue(LargeFiles.plan(.home, home: home, readsProtected: true, smallest: 5).options.skipped.contains("/Users/someone/Library"))

        let kinds = ["a.mov": LargeFile.Kind.videos, "a.mp4": .videos, "a.dmg": .diskImages, "a.iso": .diskImages,
                     "a.zip": .archives, "a.xip": .archives, "a.pdf": .documents, "a.key": .documents,
                     "a.m4a": .audio, "a.png": .pictures, "a.bin": .other]
        for (name, kind) in kinds {
            XCTAssertEqual(LargeFiles.kind(of: URL(fileURLWithPath: "/x/\(name)")), kind, name)
        }
    }
}
