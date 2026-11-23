import XCTest
@testable import Sammy

/// Stands in for the encoder: waits a moment, then writes a file of the size a test wants.
private final class FakeVideoCompressor: VideoCompressing, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [(source: URL, destination: URL, settings: VideoSettings)] = []
    /// Bytes each result gets, by source file name; 100 otherwise.
    var sizes: [String: Int] = [:]
    var failing: Set<String> = []
    var delay = Duration.milliseconds(100)

    var calls: [(source: URL, destination: URL, settings: VideoSettings)] { lock.withLock { _calls } }

    func compress(_ source: URL, to destination: URL, settings: VideoSettings, progress: @escaping @Sendable (Double) -> Void) async throws {
        lock.withLock { _calls.append((source, destination, settings)) }
        progress(0.5)
        try await Task.sleep(for: delay)
        if failing.contains(source.lastPathComponent) { throw VideoCompressor.Failure.unreadable }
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
        let model = CompressModel(compressor: FakeVideoCompressor(), defaults: defaults)
        let movie = try file("trip.mov")
        XCTAssertEqual(model.add([movie, try file("notes.txt"), folder, movie, try file("clip.MP4")]), 2)
        XCTAssertEqual(model.jobs.map(\.source.lastPathComponent), ["trip.mov", "clip.MP4"])
        XCTAssertEqual(model.jobs.first?.before, 1_000)
        XCTAssertEqual(model.add([movie]), 0, "Already in the list")
        XCTAssertEqual(model.readyCount, 2)
    }

    /// Two at a time, each saved beside its original under a name that's free; the bar adds them up.
    func testCompressesTwoAtATime() async throws {
        let fake = FakeVideoCompressor()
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
        let fake = FakeVideoCompressor()
        fake.sizes = ["small.mov": 1_000]
        fake.failing = ["broken.mov"]
        let model = CompressModel(compressor: fake, defaults: defaults)
        model.add([try file("small.mov"), try file("broken.mov")])
        model.compressAll()
        await waitUntil { model.jobs.allSatisfy(\.state.isFinished) }
        XCTAssertEqual(model.jobs[0].state, .alreadySmall)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("small (Compressed).mp4").path))
        XCTAssertEqual(model.jobs[1].state, .failed(VideoCompressor.Failure.unreadable.localizedDescription))

        fake.failing = []
        model.retry(model.jobs[1].id)
        await waitUntil { model.jobs[1].state.isFinished }
        XCTAssertEqual(model.jobs[1].state, .done(output: folder.appendingPathComponent("broken (Compressed).mp4"), after: 100))

        model.clearFinished()
        XCTAssertTrue(model.jobs.isEmpty)
    }

    /// Stopping one that's compressing or waiting; the next one starts in its place.
    func testStops() async throws {
        let fake = FakeVideoCompressor()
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

    /// The options are kept between launches, and each run uses the ones chosen when it starts.
    func testKeepsOptions() async throws {
        let fake = FakeVideoCompressor()
        let model = CompressModel(compressor: fake, defaults: defaults)
        model.settings.codec = .h264
        model.settings.container = .mov
        model.settings.maxShortSide = 720
        XCTAssertEqual(CompressModel(compressor: fake, defaults: defaults).settings, model.settings)

        model.add([try file("a.mp4")])
        model.compressAll()
        await waitUntil { model.jobs[0].state.isFinished }
        XCTAssertEqual(fake.calls.first?.settings.codec, .h264)
        XCTAssertEqual(fake.calls.first?.destination.lastPathComponent, "a (Compressed).mov")
    }
}
