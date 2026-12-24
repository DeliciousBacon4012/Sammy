import Darwin
import XCTest
@testable import Sammy

/// The disk map's walk: sizes add up, small files are summed, symlinks aren't followed.
final class DiskScannerTests: XCTestCase {
    private func allocated(_ url: URL) throws -> Int64 {
        Int64(try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize ?? 0)
    }

    func testSizesAddUpBiggestFirst() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("disk-\(UUID().uuidString)")
        let inner = root.appendingPathComponent("inner")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let big = root.appendingPathComponent("big.bin")
        let medium = inner.appendingPathComponent("medium.bin")
        try Data(count: 300_000).write(to: big)
        try Data(count: 120_000).write(to: medium)
        for n in 0..<3 { try Data("small \(n)".utf8).write(to: root.appendingPathComponent("s\(n).txt")) }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: big)

        let item = await DiskScanner.scan(root, smallestKept: 100_000)
        XCTAssertTrue(item.isFolder)
        XCTAssertEqual(item.children.map(\.name), ["big.bin", "inner"])
        XCTAssertEqual(item.children[0].size, try allocated(big))
        XCTAssertEqual(item.children[1].children.map(\.name), ["medium.bin"])
        XCTAssertEqual(item.smallerCount, 3, "Three small files, and the symlink isn't counted")
        XCTAssertEqual(item.size, item.children.map(\.size).reduce(0, +) + item.smallerSize)
        XCTAssertEqual(item.unreadable, 0)
    }

    func testStopsWhenCancelledAndCountsUnreadableFolders() async throws {
        let missing = await DiskScanner.scan(URL(fileURLWithPath: "/no/such/folder"))
        XCTAssertEqual(missing.unreadable, 1)
        XCTAssertEqual(missing.size, 0)

        let stopped = await DiskScanner.scan(URL(fileURLWithPath: "/usr"), isCancelled: { true })
        XCTAssertTrue(stopped.children.isEmpty)
    }

    func testDeepTreesAddUpSkipsFoldersAndCountsProgress() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("disk-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        // Deeper than the parallel levels, with files at each level.
        var folder = root
        for level in 0..<9 {
            folder = folder.appendingPathComponent("level\(level)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(count: 50_000).write(to: folder.appendingPathComponent("f\(level).bin"))
        }
        let skipped = root.appendingPathComponent("Skipped")
        try FileManager.default.createDirectory(at: skipped, withIntermediateDirectories: true)
        try Data(count: 50_000).write(to: skipped.appendingPathComponent("hidden.bin"))

        let progress = WalkProgress()
        let real = VolumeWalker.realPath(root.path)
        let item = await DiskScanner.scan(URL(fileURLWithPath: real), smallestKept: 1, skipped: [real + "/Skipped"], progress: progress)
        XCTAssertEqual(item.children.map(\.name), ["level0"], "The skipped folder isn't entered")
        var deepest = item.children[0]
        while let next = deepest.children.first(where: \.isFolder) { deepest = next }
        XCTAssertEqual(deepest.name, "level8")
        XCTAssertEqual(progress.tally.files, 9)
        XCTAssertEqual(progress.tally.folders, 10)
        XCTAssertEqual(progress.tally.bytes, item.size)
    }

    /// Small folders are summed with the small files, except in the folder being mapped. The map
    /// is the same after it's saved and read back.
    func testFoldsSmallFoldersAndSavesTheTree() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("disk-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for path in ["tiny/a", "big/tiny/a", "big/Ünïcode 🗂/b"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        try Data(count: 5_000).write(to: root.appendingPathComponent("tiny/a/f"))
        try Data(count: 5_000).write(to: root.appendingPathComponent("big/tiny/a/f"))
        try Data(count: 300_000).write(to: root.appendingPathComponent("big/Ünïcode 🗂/b/large"))

        let item = await DiskScanner.scan(root, smallestKept: 100_000)
        XCTAssertEqual(item.children.map(\.name), ["big", "tiny"])
        XCTAssertEqual(item.children[0].children.count, 1)
        XCTAssertEqual(item.children[0].smallerCount, 1)
        XCTAssertEqual(item.children[0].size, item.children[0].children[0].size + item.children[0].smallerSize)

        let map = DiskMap(root: item, leftOutGuarded: true)
        let read = try JSONDecoder().decode(DiskMap.self, from: JSONEncoder().encode(map))
        XCTAssertEqual(read.root.children.map(\.url.path), item.children.map(\.url.path))
        XCTAssertEqual(read.root.saved.s, item.saved.s)
        XCTAssertEqual(read.root.children[0].children[0].children[0].children[0].url.path, item.children[0].children[0].children[0].children[0].url.path)
        XCTAssertTrue(read.leftOutGuarded)
    }

    /// The fast listing says the same as Foundation, file by file.
    func testListsAFolderAsFoundationDoes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("list-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Inner"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        // Enough for more than one batch.
        for n in 0..<1500 { try Data(count: n * 7).write(to: folder.appendingPathComponent("file number \(n) é🗂.txt")) }
        try Data("x".utf8).write(to: folder.appendingPathComponent(".hidden"))
        var flagged = folder.appendingPathComponent("flagged")
        try Data("x".utf8).write(to: flagged)
        var hide = URLResourceValues()
        hide.isHidden = true
        try flagged.setResourceValues(hide)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link"), withDestinationURL: flagged)
        XCTAssertEqual(mkfifo(folder.appendingPathComponent("pipe").path, 0o600), 0)

        let listed = try XCTUnwrap(FolderListing.read(folder.path))
        XCTAssertFalse(listed.isElsewhere)
        let entries = Dictionary(uniqueKeysWithValues: listed.entries.map { ($0.name, $0) })
        XCTAssertEqual(Set(entries.keys), Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)))
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey, .isHiddenKey, .contentModificationDateKey]
        for (name, entry) in entries where entry.kind == .file {
            let values = try folder.appendingPathComponent(name).resourceValues(forKeys: keys)
            XCTAssertEqual(entry.length, Int64(values.fileSize ?? -1), name)
            XCTAssertEqual(entry.size, Int64(values.totalFileAllocatedSize ?? -1), name)
            XCTAssertEqual(entry.isHidden, values.isHidden, name)
            XCTAssertEqual(try XCTUnwrap(entry.modified).timeIntervalSince(try XCTUnwrap(values.contentModificationDate)), 0, accuracy: 0.001, name)
        }
        XCTAssertEqual(entries["Inner"]?.kind, .folder)
        XCTAssertEqual(entries["link"]?.kind, .link)
        XCTAssertEqual(entries["pipe"]?.kind, .other)
        XCTAssertNil(FolderListing.read("/no/such/folder"))
        XCTAssertEqual(FolderListing.read("/dev", on: FolderListing.volume(of: "/"))?.isElsewhere, true)
        XCTAssertGreaterThan(try XCTUnwrap(FolderListing.spaceUsed(by: "/System/Volumes/Data")), 0)
    }

    /// A map stays while its place is measured again, after Stop, and after quitting.
    @MainActor
    func testMapsStayUntilANewerOneIsDone() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("maps-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let (one, two) = (base.appendingPathComponent("one", isDirectory: true), base.appendingPathComponent("two", isDirectory: true))
        for folder in [one, two] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("inner"), withIntermediateDirectories: true)
            try Data(count: 2_000_000).write(to: folder.appendingPathComponent("inner/big.bin"))
        }
        let saved = SavedList<DiskMap>(url: base.appendingPathComponent("saved/maps.json"))
        let model = DiskMapModel(saved: saved)
        model.show(one)
        await model.waitUntilDone()
        model.open(try XCTUnwrap(model.current?.children.first))
        model.scan(one)
        XCTAssertTrue(model.isMeasuringShown)
        XCTAssertEqual(model.path.map(\.lastPathComponent), ["one", "inner"])
        XCTAssertEqual(model.current?.name, "inner", "Still there to look through")
        model.stop()
        XCTAssertEqual(model.current?.name, "inner")

        model.show(two)
        XCTAssertNil(model.root)
        model.show(one)
        XCTAssertNotNil(model.root, "Another place is measured while this one shows")
        XCTAssertFalse(model.isMeasuringShown)
        await model.waitUntilDone()
        XCTAssertEqual(model.maps.count, 2)
        XCTAssertEqual(model.path.map(\.lastPathComponent), ["one"])
        model.show(two)
        XCTAssertFalse(model.isScanning, "Already measured")
        await model.finishSaving()

        let next = DiskMapModel(saved: saved)
        await next.load()
        XCTAssertEqual(next.maps.count, 2)
        XCTAssertEqual(next.root?.name, "two")
        XCTAssertEqual(next.root?.children.first?.children.map(\.name), ["big.bin"])
    }

    /// The pointer finds the slice under it, clockwise from the top.
    @MainActor
    func testFindsTheSliceUnderThePointer() {
        func file(_ name: String, _ size: Int64) -> DiskItem { DiskItem(url: URL(fileURLWithPath: "/x/\(name)"), size: size, isFolder: false) }
        let folder = DiskItem(url: URL(fileURLWithPath: "/x"), size: 100, isFolder: true, children: [file("half", 50), file("quarter", 25)], smallerSize: 25, smallerCount: 9)
        let slices = DiskSlice.slices(of: folder)
        XCTAssertEqual(slices.map(\.size), [50, 25, 25])
        XCTAssertEqual(DiskSlice.colors(for: folder).count, 2)
        let size = CGSize(width: 200, height: 300)
        func name(_ x: Double, _ y: Double) -> String? { DiskSlice.slice(at: CGPoint(x: x, y: y), in: size, of: slices)?.id }
        XCTAssertEqual(name(190, 150), "/x/half", "Right")
        XCTAssertEqual(name(60, 230), "/x/quarter", "Bottom left")
        XCTAssertEqual(name(60, 70), "rest", "Top left")
        XCTAssertNil(name(100, 150), "The hole")
        XCTAssertNil(name(5, 5), "Outside")
    }

    @MainActor
    func testWholeDiskSkipsMountsAndGuardedFoldersWithoutAccess() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let withAccess = DiskMapModel.skipped(for: VolumeWalker.startupData, readsGuarded: true, home: home)
        XCTAssertEqual(withAccess.all, ["/System/Volumes/Data/Volumes", "/System/Volumes/Data/home", "/System/Volumes/Data/mnt"])
        XCTAssertTrue(withAccess.guarded.isEmpty)
        let without = DiskMapModel.skipped(for: VolumeWalker.startupData, readsGuarded: false, home: home)
        XCTAssertTrue(without.all.contains("/System/Volumes/Data/Users/someone/Desktop"))
        XCTAssertTrue(DiskMapModel.skipped(for: home, readsGuarded: false, home: home).all.contains("/Users/someone/Downloads"))
        XCTAssertTrue(DiskMapModel.skipped(for: home, readsGuarded: true, home: home).all.isEmpty)
    }

    @MainActor
    func testModelOpensFoldersAndTrashesFromTheTree() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("diskmap-\(UUID().uuidString)")
        let inner = root.appendingPathComponent("inner")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try Data(count: 2_000_000).write(to: root.appendingPathComponent("big.bin"))
        let medium = inner.appendingPathComponent("medium.bin")
        try Data(count: 1_500_000).write(to: medium)
        let trashFolder = FileManager.default.temporaryDirectory.appendingPathComponent("diskmap-trash-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: trashFolder) }

        let model = DiskMapModel(trash: FolderTrash(folder: trashFolder))
        model.scan(root)
        XCTAssertTrue(model.isScanning)
        await model.waitUntilDone()
        XCTAssertFalse(model.isScanning)
        let total = try XCTUnwrap(model.root?.size)
        let folder = try XCTUnwrap(model.current?.children.first { $0.name == "inner" })
        model.open(folder)
        XCTAssertEqual(model.path.map(\.lastPathComponent), [root.lastPathComponent, "inner"])
        XCTAssertEqual(model.current?.children.map(\.name), ["medium.bin"])

        let file = try XCTUnwrap(model.current?.children.first)
        model.moveToTrash(file)
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: medium.path))
        XCTAssertEqual(model.current?.children, [])
        XCTAssertEqual(model.current?.size, folder.size - file.size)
        XCTAssertEqual(model.root?.size, total - file.size)

        model.goUp()
        XCTAssertEqual(model.path.map(\.lastPathComponent), [root.lastPathComponent])
        model.moveToTrash(try XCTUnwrap(model.root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path), "The folder being mapped is never trashed")
    }

    func testReadsSnapshotDatesNewestFirst() {
        let dates = SystemDataReader.snapshots("""
        Snapshots for disk /:
        com.apple.TimeMachine.2026-11-20-090000.local
        com.apple.TimeMachine.2026-11-26-120000.local
        com.apple.os.update-ABC
        """)
        XCTAssertEqual(dates.count, 2)
        XCTAssertGreaterThan(dates[0], dates[1])
        let parts = Calendar(identifier: .gregorian).dateComponents(in: .current, from: dates[0])
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour], [2026, 11, 26, 12])
        XCTAssertEqual(SystemDataReader.snapshots("Snapshots for disk /:\n"), [])
    }

    func testReadsSystemDataParts() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)")
        let caches = home.appendingPathComponent("Library/Caches/com.example")
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let cache = caches.appendingPathComponent("blob")
        try Data(count: 200_000).write(to: cache)
        let commands = FakeCommands()
        commands.set(.tmutil, ["listlocalsnapshots", "/"], "Snapshots for disk /:\ncom.apple.TimeMachine.2026-11-26-120000.local\n")

        let data = await SystemDataReader.read(home: home, commands: commands)
        XCTAssertGreaterThan(data.capacity, 0)
        XCTAssertGreaterThanOrEqual(data.availableForImportant, data.available)
        XCTAssertEqual(data.used + data.available, data.capacity)
        XCTAssertEqual(data.snapshots.count, 1)
        XCTAssertEqual(Set(data.parts.map(\.kind)), Set(SystemData.Kind.allCases))
        let userCaches = try XCTUnwrap(data.parts.first { $0.kind == .userCaches })
        XCTAssertEqual(userCaches.size, Int64(try cache.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize ?? 0))
        XCTAssertEqual(userCaches.unreadable, 0)
        XCTAssertEqual(data.parts.first { $0.kind == .userLogs }?.size, 0, "A missing folder takes no space")
        XCTAssertEqual(commands.runs, [["listlocalsnapshots", "/"]])
    }
}
