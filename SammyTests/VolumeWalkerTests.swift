import Synchronization
import XCTest
@testable import Sammy

/// The whole-disk walker: what it reports, what it passes by, and the paths it shows.
final class VolumeWalkerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("walker-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ path: String, bytes: Int) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
    }

    private func walk(_ options: VolumeWalker.Options = .init(), width: Int = 4) async -> (files: [String], tally: WalkProgress.Tally) {
        let found = Mutex<[WalkedFile]>([])
        let progress = WalkProgress()
        await VolumeWalker.walk([root], options: options, width: width, progress: progress) { batch in
            found.withLock { $0 += batch }
        }
        let prefix = VolumeWalker.realPath(root.path) + "/"
        let names = found.withLock { $0 }.map { $0.url.path.replacingOccurrences(of: prefix, with: "") }
        return (names.sorted(), progress.tally)
    }

    func testFindsEveryFileOnceInParallel() async throws {
        for folder in 0..<20 {
            for index in 0..<5 { try file("a\(folder)/b/c\(index).bin", bytes: 10) }
        }
        try file("top.bin", bytes: 10)
        let result = await walk(width: 6)
        XCTAssertEqual(result.files.count, 101)
        XCTAssertEqual(Set(result.files).count, 101)
        XCTAssertEqual(result.tally.files, 101)
        XCTAssertEqual(result.tally.folders, 1 + 20 * 2)
        XCTAssertEqual(result.tally.unreadable, 0)
    }

    func testSmallFilesAreCountedButNotReported() async throws {
        try file("big.bin", bytes: 200_000)
        try file("small.bin", bytes: 10)
        let result = await walk(VolumeWalker.Options(smallest: 100_000))
        XCTAssertEqual(result.files, ["big.bin"])
        XCTAssertEqual(result.tally.files, 2)
        XCTAssertGreaterThanOrEqual(result.tally.bytes, 200_000)
    }

    func testPassesBySkippedFoldersHiddenFilesPackagesAndSymlinks() async throws {
        try file("keep/a.bin", bytes: 10)
        try file("skip/b.bin", bytes: 10)
        try file(".hidden/c.bin", bytes: 10)
        try file(".dotfile", bytes: 10)
        try file("Thing.app/Contents/d.bin", bytes: 10)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: root.appendingPathComponent("keep"))

        let everything = await walk()
        XCTAssertEqual(everything.files, [".dotfile", ".hidden/c.bin", "Thing.app/Contents/d.bin", "keep/a.bin", "skip/b.bin"])

        var options = VolumeWalker.Options(entersPackages: false, skipsHidden: true)
        options.skipped = [root.appendingPathComponent("skip").path]
        let chosen = await walk(options)
        XCTAssertEqual(chosen.files, ["keep/a.bin"])
    }

    func testStopsWhenAsked() async throws {
        for folder in 0..<50 { try file("f\(folder)/x.bin", bytes: 10) }
        let stop = StopFlag()
        stop.set()
        let found = Mutex(0)
        await VolumeWalker.walk([root], stop: stop) { batch in found.withLock { $0 += batch.count } }
        XCTAssertEqual(found.withLock { $0 }, 0)
    }

    func testUnreadableFoldersAreCounted() async throws {
        try file("locked/a.bin", bytes: 10)
        let locked = root.appendingPathComponent("locked")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let result = await walk()
        XCTAssertEqual(result.files, [])
        XCTAssertEqual(result.tally.unreadable, 1)
    }

    func testDataVolumePathsShowTheirFirmlinks() {
        let links = VolumeWalker.parseFirmlinks("/Applications\tApplications\n/Users\tUsers\n/usr/local\tusr/local\nnonsense\n")
        XCTAssertEqual(links["Users"], "/Users")
        let data = VolumeWalker.startupData
        XCTAssertEqual(VolumeWalker.shownURL(data.appendingPathComponent("Users/me/a.mov"), firmlinks: links).path, "/Users/me/a.mov")
        XCTAssertEqual(VolumeWalker.shownURL(data.appendingPathComponent("usr/local/bin/x"), firmlinks: links).path, "/usr/local/bin/x")
        XCTAssertEqual(VolumeWalker.shownURL(data.appendingPathComponent(".Spotlight-V100/x"), firmlinks: links).path, data.path + "/.Spotlight-V100/x")
        XCTAssertEqual(VolumeWalker.shownURL(URL(fileURLWithPath: "/Users/me/a"), firmlinks: links).path, "/Users/me/a")
    }

    func testThisMacHasFirmlinks() {
        XCTAssertEqual(VolumeWalker.firmlinks["Users"], "/Users")
    }
}
