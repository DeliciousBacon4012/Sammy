import XCTest
@testable import Sammy

/// Duplicates on a made-up home folder.
@MainActor
final class DuplicatesTests: XCTestCase {
    private var home: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("SammyDuplicates-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // A suite named by a file path keeps test defaults out of ~/Library/Preferences.
        suite = home.appendingPathComponent("defaults").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: home)
    }

    private func bytes(_ count: Int = 1_500_000, seed: UInt8 = 7) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31) &+ seed })
    }

    @discardableResult
    private func file(_ path: String, _ data: Data, modified: Date? = nil) throws -> URL {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        return url
    }

    private func model(saved: SavedList<DuplicatesModel.Found> = SavedList(url: nil)) -> (DuplicatesModel, AppsModel, URL) {
        let trash = home.appendingPathComponent("Trash")
        let services = AppsServices(trash: FakeTrash(folder: trash), admin: FakeAdminRunner(), running: FakeRunningApps(), log: RemovalLog(url: nil), hasFullDiskAccess: true, isDryRun: false)
        let apps = AppsModel(services: services, roots: [], locations: [], defaults: defaults)
        return (DuplicatesModel(apps: apps, home: home, saved: saved), apps, trash)
    }

    private func names(_ group: DuplicateGroup?) -> [String] {
        let prefix = VolumeWalker.realPath(home.path) + "/"
        return (group?.files ?? []).map { $0.url.path.replacingOccurrences(of: prefix, with: "") }.sorted()
    }

    func testFindsCopiesButNotLookalikesLinksSmallFilesOrLibrary() async throws {
        let original = try file("Movies/Trip.mov", bytes(), modified: .now.addingTimeInterval(-86_400))
        try file("Desktop/Trip copy.mov", bytes())
        // Same size, different at the ends: the quick hash tells them apart.
        var ends = bytes()
        ends[0] = 0xFF
        try file("Movies/Ends.mov", ends)
        // Same size and ends, different in the middle: only the full hash does.
        var middle = bytes()
        middle[700_000] = middle[700_000] &+ 1
        try file("Movies/Middle.mov", middle)
        try FileManager.default.linkItem(at: original, to: home.appendingPathComponent("Movies/Trip link.mov"))
        try file("Small/a.txt", bytes(1000))
        try file("Small/b.txt", bytes(1000))
        try file("Library/Caches/Trip.mov", bytes())

        let (model, _, _) = model()
        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.groups.count, 1)
        let group = model.groups.first
        XCTAssertEqual(names(group).count, 2, "The hard link is the same file, not a copy")
        XCTAssertTrue(names(group).contains("Desktop/Trip copy.mov"))
        XCTAssertEqual(group?.length, 1_500_000)
        XCTAssertGreaterThan(model.compared.of, 0)
    }

    /// Opening Sammy again shows the last list, without copies that were edited since.
    func testTheListIsThereAfterALaunch() async throws {
        try file("Movies/A.mov", bytes(), modified: .now.addingTimeInterval(-3 * 86_400))
        try file("Movies/B.mov", bytes(), modified: .now.addingTimeInterval(-2 * 86_400))
        try file("Movies/C.mov", bytes(), modified: .now.addingTimeInterval(-86_400))
        try file("Movies/X.mov", bytes(seed: 9))
        try file("Movies/Y.mov", bytes(seed: 9))
        let saved = SavedList<DuplicatesModel.Found>(url: home.appendingPathComponent("Saved/duplicates.json"))
        let (first, _, _) = model(saved: saved)
        await first.load()
        await first.waitForFinding()
        XCTAssertEqual(first.groups.count, 2)
        await first.finishSaving()
        try file("Movies/B.mov", bytes(seed: 3))
        try file("Movies/Y.mov", bytes(2_000_000))

        let (next, _, _) = model(saved: saved)
        await next.load()
        XCTAssertFalse(next.isFinding)
        XCTAssertEqual(next.groups.map { $0.files.map(\.url.lastPathComponent).sorted() }, [["A.mov", "C.mov"]])
        XCTAssertEqual(next.chosen.map(\.lastPathComponent), ["C.mov"])
    }

    func testAClonesSpaceIsShared() async throws {
        let original = try file("Movies/Trip.mov", bytes())
        try FileManager.default.copyItem(at: original, to: home.appendingPathComponent("Movies/Trip clone.mov"))
        let (model, _, _) = model()
        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.groups.first?.files.count, 2)
        XCTAssertEqual(model.groups.first?.files.map(\.freed), [0, 0], "Clones share every block")
        XCTAssertEqual(model.groups.first.map(model.freed(by:)), 0)
    }

    func testKeepsOneCopyByTheRuleAndMovesTheRest() async throws {
        try file("Movies/Old.mov", bytes(), modified: .now.addingTimeInterval(-3 * 86_400))
        try file("Movies/Copies/Middle.mov", bytes(), modified: .now.addingTimeInterval(-2 * 86_400))
        try file("Movies/New.mov", bytes(), modified: .now.addingTimeInterval(-86_400))
        let (model, apps, trash) = model()
        model.find()
        await model.waitForFinding()
        let group = try XCTUnwrap(model.groups.first)
        XCTAssertEqual(model.kept(in: group)?.url.lastPathComponent, "Old.mov")
        XCTAssertEqual(model.chosen.map(\.lastPathComponent).sorted(), ["Middle.mov", "New.mov"])

        model.keepRule = .newest
        XCTAssertEqual(model.chosen.map(\.lastPathComponent).sorted(), ["Middle.mov", "Old.mov"])
        model.keepRule = .shortestPath
        XCTAssertFalse(model.chosen.contains { $0.lastPathComponent == "New.mov" }, "Movies/New.mov is shorter than Movies/Copies/Middle.mov")

        // Even with every copy ticked, the kept one stays.
        model.chosen = Set(group.files.map(\.url))
        await model.remove()
        XCTAssertNil(apps.errorMessage)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path).count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.appendingPathComponent("Movies/New.mov").path))
        XCTAssertTrue(model.groups.isEmpty, "One copy left isn't a duplicate")
        XCTAssertEqual(apps.removals.map(\.appName), ["Duplicates"])
    }

    /// Between finding and removing, the kept copy went away or a copy was edited: the last good
    /// copy and the edited one both stay.
    func testNeverMovesTheLastCopyOrAChangedOne() async throws {
        let old = try file("Movies/Old.mov", bytes(), modified: .now.addingTimeInterval(-3 * 86_400))
        let middle = try file("Movies/Middle.mov", bytes(), modified: .now.addingTimeInterval(-2 * 86_400))
        let new = try file("Movies/New.mov", bytes(), modified: .now.addingTimeInterval(-86_400))
        let (model, _, trash) = model()
        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.chosen.count, 2)
        try FileManager.default.removeItem(at: old)
        try bytes(seed: 9).write(to: new)
        await model.remove()
        XCTAssertTrue(FileManager.default.fileExists(atPath: middle.path), "The only copy left of those bytes")
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.path), "It isn't a copy anymore")
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: trash.path)) ?? [], [])
        XCTAssertTrue(model.groups.isEmpty)
    }

    func testPlanLeavesOutEveryLibrary() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let disk = Duplicates.plan(.wholeDisk, home: home, readsProtected: true).options.skipped
        XCTAssertTrue(disk.contains("/System/Volumes/Data/Library"))
        XCTAssertTrue(disk.contains("/System/Volumes/Data/Users/someone/Library"))
        XCTAssertTrue(Duplicates.plan(.home, home: home, readsProtected: true).options.skipped.contains("/Users/someone/Library"))
    }
}


