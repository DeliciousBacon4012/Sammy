import XCTest
@testable import Sammy

/// Stands in for the encoders: waits a moment, then writes a file of the size a test wants.
private final class FakeCompressor: MediaCompressing, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [(source: URL, destination: URL, settings: VideoSettings)] = []
    private var _imageCalls: [(source: URL, destination: URL, settings: ImageSettings)] = []
    private var _pdfCalls: [(source: URL, destination: URL, settings: PDFSettings)] = []
    private var _conversions: [(source: URL, destination: URL, gif: GIFSettings)] = []
    /// Bytes each result gets, by source file name; 100 otherwise.
    var sizes: [String: Int] = [:]
    var failing: Set<String> = []
    var delay = Duration.milliseconds(100)

    var calls: [(source: URL, destination: URL, settings: VideoSettings)] { lock.withLock { _calls } }
    var imageCalls: [(source: URL, destination: URL, settings: ImageSettings)] { lock.withLock { _imageCalls } }
    var pdfCalls: [(source: URL, destination: URL, settings: PDFSettings)] { lock.withLock { _pdfCalls } }
    var conversions: [(source: URL, destination: URL, gif: GIFSettings)] { lock.withLock { _conversions } }

    func compress(_ source: URL, to destination: URL, settings: VideoSettings, progress: @escaping @Sendable (Double) -> Void) async throws {
        lock.withLock { _calls.append((source, destination, settings)) }
        progress(0.5)
        try await Task.sleep(for: delay)
        if failing.contains(source.lastPathComponent) { throw VideoCompressor.Failure.unwritable }
        try Data(count: sizes[source.lastPathComponent] ?? 100).write(to: destination)
        progress(1)
    }

    func compress(_ source: URL, to destination: URL, settings: ImageSettings) async throws {
        lock.withLock { _imageCalls.append((source, destination, settings)) }
        try await Task.sleep(for: delay)
        try Data(count: sizes[source.lastPathComponent] ?? 100).write(to: destination)
    }

    func compress(_ source: URL, to destination: URL, settings: PDFSettings) async throws {
        lock.withLock { _pdfCalls.append((source, destination, settings)) }
        try await Task.sleep(for: delay)
        try Data(count: sizes[source.lastPathComponent] ?? 100).write(to: destination)
    }

    func convert(_ source: URL, to destination: URL, video: VideoSettings, gif: GIFSettings, progress: @escaping @Sendable (Double) -> Void) async throws {
        lock.withLock { _conversions.append((source, destination, gif)) }
        progress(0.5)
        try await Task.sleep(for: delay)
        try Data(count: sizes[source.lastPathComponent] ?? 100).write(to: destination)
        progress(1)
    }
}

@MainActor
final class CompressModelTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyCompress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A suite named by a file path keeps test defaults out of ~/Library/Preferences.
        suite = folder.appendingPathComponent("defaults").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    /// A pretend video of 1,000 bytes.
    private func file(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(count: 1_000).write(to: url)
        return url
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<300 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), "Timed out", file: file, line: line)
    }

    func testAddsVideosOnce() throws {
        let model = CompressModel(compressor: FakeCompressor(), defaults: defaults)
        let movie = try file("trip.mov")
        XCTAssertEqual(model.add([movie, try file("notes.txt"), folder, movie, try file("clip.MP4")]), 2)
        XCTAssertEqual(model.jobs.map(\.source.lastPathComponent), ["trip.mov", "clip.MP4"])
        XCTAssertEqual(model.jobs.first?.before, 1_000)
        XCTAssertEqual(model.add([movie]), 0, "Already in the list")
        XCTAssertEqual(model.readyCount, 2)
    }

    /// Two at a time, each saved beside its original under a name that's free; the bar adds them up.
    func testCompressesTwoAtATime() async throws {
        let fake = FakeCompressor()
        let model = CompressModel(compressor: fake, defaults: defaults)
        try Data().write(to: folder.appendingPathComponent("a (Compressed).mp4"))
        model.add([try file("a.mov"), try file("b.mov"), try file("c.mov")])
        model.compressAll()
        XCTAssertEqual(model.jobs.count { $0.state.isCompressing }, 2)
        XCTAssertEqual(model.jobs.last?.state, .waiting)
        XCTAssertTrue(model.isCompressing)

        await waitUntil { model.jobs.allSatisfy(\.state.isFinished) }
        XCTAssertEqual(fake.calls.map(\.destination.lastPathComponent), ["a (Compressed 2).mp4", "b (Compressed).mp4", "c (Compressed).mp4"])
        XCTAssertEqual(model.jobs[0].state, .done(output: folder.appendingPathComponent("a (Compressed 2).mp4"), after: 100))
        XCTAssertEqual(model.saved.before, 3_000)
        XCTAssertEqual(model.saved.after, 300)
        XCTAssertEqual(CompressView.percent(before: 3_000, after: 300), "−90%")
        XCTAssertFalse(model.isCompressing)
    }

    /// A copy no smaller is thrown away; a failure says why and can be tried again.
    func testAlreadySmallAndFailures() async throws {
        let fake = FakeCompressor()
        fake.sizes = ["small.mov": 1_000]
        fake.failing = ["broken.mov"]
        let model = CompressModel(compressor: fake, defaults: defaults)
        model.add([try file("small.mov"), try file("broken.mov")])
        model.compressAll()
        await waitUntil { model.jobs.allSatisfy(\.state.isFinished) }
        XCTAssertEqual(model.jobs[0].state, .alreadySmall)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("small (Compressed).mp4").path))
        XCTAssertEqual(model.jobs[1].state, .failed(VideoCompressor.Failure.unwritable.localizedDescription, canRetry: true))
        XCTAssertFalse(CompressModel.canRetry(after: PDFCompressor.Failure.protected), "A password stays a password")
        XCTAssertFalse(CompressModel.canRetry(after: VideoCompressor.Failure.noVideo))
        XCTAssertEqual(CompressView.percent(before: 63_289_668, after: 158_387), "−99%", "Never −100% while something's left")

        fake.failing = []
        model.retry(model.jobs[1].id)
        await waitUntil { model.jobs[1].state.isFinished }
        XCTAssertEqual(model.jobs[1].state, .done(output: folder.appendingPathComponent("broken (Compressed).mp4"), after: 100))

        model.clearFinished()
        XCTAssertTrue(model.jobs.isEmpty)
    }

    /// Stopping one that's compressing or waiting; the next one starts in its place.
    func testStops() async throws {
        let fake = FakeCompressor()
        fake.delay = .seconds(5)
        let model = CompressModel(compressor: fake, defaults: defaults)
        model.parallel = 1
        model.add([try file("a.mov"), try file("b.mov"), try file("c.mov")])
        model.compressAll()
        model.cancel(model.jobs[2].id)
        XCTAssertEqual(model.jobs[2].state, .canceled)
        model.cancel(model.jobs[0].id)
        await waitUntil { model.jobs[0].state == .canceled }
        await waitUntil { model.jobs[1].state.isCompressing }
        model.cancelAll()
        await waitUntil { !model.isCompressing }
        XCTAssertEqual(model.jobs.map(\.state), [.canceled, .canceled, .canceled])
    }

    /// Pictures macOS can read join the list (not SVGs; GIFs as GIFs); each keeps its format unless
    /// asked, under a name that keeps the original's extension as typed.
    func testImages() async throws {
        let fake = FakeCompressor()
        let model = CompressModel(compressor: fake, defaults: defaults)
        XCTAssertEqual(model.add([try file("IMG_0001.JPG"), try file("shot.png"), try file("party.gif"), try file("logo.svg"), try file("clip.mov")]), 4)
        XCTAssertEqual(model.jobs.map(\.kind), [.image, .image, .gif, .video])
        XCTAssertNil(model.estimate(for: model.jobs[0]))
        XCTAssertEqual(CompressView.count(model.jobs), "1 video, 2 images, and 1 GIF")

        model.compressAll()
        await waitUntil { model.jobs.allSatisfy(\.state.isFinished) }
        XCTAssertEqual(fake.imageCalls.map(\.destination.lastPathComponent).sorted(), ["IMG_0001 (Compressed).JPG", "shot (Compressed).png"])
        XCTAssertEqual(fake.calls.map(\.destination.lastPathComponent), ["clip (Compressed).mp4"])

        model.clearFinished()
        model.imageSettings.format = .heic
        model.imageSettings.maxLongSide = 1920
        model.add([try file("shot 2.png")])
        model.compressAll()
        await waitUntil { model.jobs.allSatisfy(\.state.isFinished) }
        let last = try XCTUnwrap(fake.imageCalls.last)
        XCTAssertEqual(last.destination.lastPathComponent, "shot 2 (Compressed).heic")
        XCTAssertEqual(last.settings.maxLongSide, 1920)
        XCTAssertEqual(CompressModel(compressor: fake, defaults: defaults).imageSettings, model.imageSettings, "Kept between launches")
    }

    /// PDFs join the list, keep their extension as typed, and use the PDF options.
    func testPDFs() async throws {
        let fake = FakeCompressor()
        let model = CompressModel(compressor: fake, defaults: defaults)
        model.pdfSettings.quality = .smaller
        XCTAssertEqual(model.add([try file("Scan.PDF"), try file("a.png"), try file("b.mov")]), 3)
        XCTAssertEqual(model.jobs.first?.kind, .pdf)
        XCTAssertEqual(CompressView.count(model.jobs), "1 video, 1 image, and 1 PDF")
        model.compressAll()
        await waitUntil { model.jobs.allSatisfy(\.state.isFinished) }
        XCTAssertEqual(fake.pdfCalls.map(\.destination.lastPathComponent), ["Scan (Compressed).PDF"])
        XCTAssertEqual(fake.pdfCalls.first?.settings.quality, .smaller)
        XCTAssertEqual(CompressModel(compressor: fake, defaults: defaults).pdfSettings.quality, .smaller, "Kept between launches")
    }

    /// GIFs become videos; with GIF chosen, videos become GIFs and GIFs smaller GIFs. A GIF
    /// bigger than its video is kept, since that's what was asked for.
    func testGIFs() async throws {
        let fake = FakeCompressor()
        fake.sizes = ["clip.mov": 5_000]
        let model = CompressModel(compressor: fake, defaults: defaults)
        XCTAssertEqual(model.add([try file("dance.gif"), try file("clip.mov")]), 2)
        XCTAssertEqual(model.jobs.map(\.kind), [.gif, .video])
        XCTAssertEqual(CompressView.count(model.jobs), "1 video and 1 GIF")
        model.compressAll()
        await waitUntil { model.jobs.allSatisfy(\.state.isFinished) }
        XCTAssertEqual(fake.conversions.map(\.destination.lastPathComponent), ["dance (Compressed).mp4"])
        XCTAssertEqual(fake.calls.map(\.destination.lastPathComponent), ["clip (Compressed).mp4"])
        XCTAssertEqual(model.jobs[1].state, .alreadySmall, "Compressing still throws away a bigger copy")

        model.clearFinished()
        model.gifSettings.makesGIFs = true
        model.add([try file("dance.gif"), try file("clip.mov")])
        XCTAssertNil(model.estimate(for: model.jobs[1]), "No estimate for a GIF")
        model.compressAll()
        await waitUntil { model.jobs.allSatisfy(\.state.isFinished) }
        XCTAssertEqual(fake.conversions.suffix(2).map(\.destination.lastPathComponent).sorted(), ["clip (Compressed).gif", "dance (Compressed).gif"])
        XCTAssertEqual(model.jobs[1].state, .done(output: folder.appendingPathComponent("clip (Compressed).gif"), after: 5_000), "A bigger GIF is kept")
        XCTAssertEqual(CompressView.percent(before: 1_000, after: 5_000), "+400%")
        XCTAssertTrue(CompressModel(compressor: fake, defaults: defaults).gifSettings.makesGIFs, "Kept between launches")
    }

    /// With Replace Originals, the original goes to the Trash and the copy takes its name,
    /// with the copy's extension; one that comes out no smaller leaves the original alone.
    func testReplacesOriginals() async throws {
        let fake = FakeCompressor()
        fake.sizes = ["small.mov": 1_000]
        let trashFolder = folder.appendingPathComponent("Trash")
        try FileManager.default.createDirectory(at: trashFolder, withIntermediateDirectories: true)
        let model = CompressModel(compressor: fake, defaults: defaults) { url in
            try FileManager.default.moveItem(at: url, to: trashFolder.appendingPathComponent(url.lastPathComponent))
        }
        model.replacesOriginals = true
        XCTAssertTrue(CompressModel(compressor: fake, defaults: defaults).replacesOriginals, "Kept between launches")
        try Data().write(to: folder.appendingPathComponent("taken.mp4"))
        model.add([try file("trip.mov"), try file("scan.pdf"), try file("taken.mov"), try file("small.mov")])
        model.compressAll()
        await waitUntil { model.jobs.allSatisfy(\.state.isFinished) }

        XCTAssertEqual(model.jobs[0].state, .done(output: folder.appendingPathComponent("trip.mp4"), after: 100))
        XCTAssertEqual(model.jobs[1].state, .done(output: folder.appendingPathComponent("scan.pdf"), after: 100))
        XCTAssertEqual(model.jobs[2].state, .done(output: folder.appendingPathComponent("taken (Compressed).mp4"), after: 100), "The name was taken")
        XCTAssertEqual(model.jobs[3].state, .alreadySmall)
        let trashed = try FileManager.default.contentsOfDirectory(atPath: trashFolder.path).sorted()
        XCTAssertEqual(trashed, ["scan.pdf", "taken.mov", "trip.mov"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("small.mov").path))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("scan.pdf")).count, 100, "The copy, not the original")
    }

    /// The options are kept between launches, and each run uses the ones chosen when it starts.
    func testKeepsOptions() async throws {
        let fake = FakeCompressor()
        let model = CompressModel(compressor: fake, defaults: defaults)
        model.videoSettings.codec = .h264
        model.videoSettings.container = .mov
        model.videoSettings.maxShortSide = 720
        XCTAssertEqual(CompressModel(compressor: fake, defaults: defaults).videoSettings, model.videoSettings)

        model.add([try file("a.mp4")])
        model.compressAll()
        await waitUntil { model.jobs[0].state.isFinished }
        XCTAssertEqual(fake.calls.first?.settings.codec, .h264)
        XCTAssertEqual(fake.calls.first?.destination.lastPathComponent, "a (Compressed).mov")
    }
}
