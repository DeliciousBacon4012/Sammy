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
}
