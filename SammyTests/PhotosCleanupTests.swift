import XCTest
@testable import Sammy

/// Photos cleanup against a folder that stands in for the library; the real one is never read.
final class PhotosCleanupTests: XCTestCase {
    private var folder: URL!
    private var trashFolder: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("PhotosCleanupTests-\(UUID().uuidString)")
        folder = base.appendingPathComponent("Library")
        trashFolder = base.appendingPathComponent("Trash")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trashFolder, withIntermediateDirectories: true)
        let picture = Data(repeating: 7, count: 4096)
        try picture.write(to: folder.appendingPathComponent("IMG_0001.jpg"))
        try picture.write(to: folder.appendingPathComponent("IMG_0001 copy.jpg"))
        try Data(repeating: 8, count: 4096).write(to: folder.appendingPathComponent("IMG_0002.jpg"))
        try Data(repeating: 1, count: 2048).write(to: folder.appendingPathComponent("Screenshot 2026-01-02.png"))
        try Data(repeating: 2, count: 90_000).write(to: folder.appendingPathComponent("Big clip.mov"))
        try Data(repeating: 3, count: 10_000).write(to: folder.appendingPathComponent("Small clip.mp4"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    private func name(_ item: PhotoItem) -> String { (item.id as NSString).lastPathComponent }

    @MainActor
    func testNothingIsReadUntilAccessIsAllowed() async {
        let model = PhotosCleanupModel(library: FolderPhotoLibrary(root: folder, access: .notAsked, trash: FolderTrash(folder: trashFolder)))
        model.read()
        await model.waitUntilRead()
        XCTAssertNil(model.items)
        model.requestAccess()
        try? await Task.sleep(for: .milliseconds(100))
        await model.waitUntilRead()
        XCTAssertEqual(model.access, .allowed)
        XCTAssertEqual(model.items?.count, 6)
    }

    @MainActor
    func testVideosScreenshotsAndDuplicates() async {
        let model = PhotosCleanupModel(library: FolderPhotoLibrary(root: folder, trash: FolderTrash(folder: trashFolder)))
        model.read()
        await model.waitUntilRead()
        XCTAssertEqual(model.bigVideos.map(name), ["Big clip.mov", "Small clip.mp4"])
        XCTAssertEqual(model.screenshots.map(name), ["Screenshot 2026-01-02.png"])

        model.tab = .duplicates
        model.findDuplicates()
        await model.waitUntilRead()
        XCTAssertEqual(model.duplicates?.count, 1)
        XCTAssertEqual(Set(model.duplicates?.first?.map(name) ?? []), ["IMG_0001.jpg", "IMG_0001 copy.jpg"])
        XCTAssertEqual(model.duplicates.map { $0.map(PhotoDuplicates.extra) }, [4096])

        // Select Extra Copies keeps the oldest of each set.
        model.selectAll()
        XCTAssertEqual(model.selection.count, 1)
        XCTAssertEqual(model.selectedSize, 4096)
    }

    /// What was picked on one tab is out of sight on the next, so Delete there must not take it.
    @MainActor
    func testChangingTabsClearsTheSelection() async throws {
        let model = PhotosCleanupModel(library: FolderPhotoLibrary(root: folder, trash: FolderTrash(folder: trashFolder)))
        model.read()
        await model.waitUntilRead()
        let clip = try XCTUnwrap(model.bigVideos.first)
        model.toggle(clip)
        model.tab = .screenshots
        XCTAssertTrue(model.selection.isEmpty)
        model.deleteSelected()
        await model.waitUntilRead()
        XCTAssertTrue(FileManager.default.fileExists(atPath: clip.id))
    }

    @MainActor
    func testDeleteRemovesTheSelection() async throws {
        let model = PhotosCleanupModel(library: FolderPhotoLibrary(root: folder, trash: FolderTrash(folder: trashFolder)))
        model.read()
        await model.waitUntilRead()
        let clip = try XCTUnwrap(model.bigVideos.first)
        model.toggle(clip)
        model.deleteSelected()
        await model.waitUntilRead()
        XCTAssertTrue(model.selection.isEmpty)
        XCTAssertEqual(model.bigVideos.map(name), ["Small clip.mp4"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: clip.id))
        XCTAssertNil(model.errorMessage)
    }
}
