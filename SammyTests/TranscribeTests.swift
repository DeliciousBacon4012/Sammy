import CoreMedia
import Speech
import XCTest
@testable import Sammy

/// Subtitles and text from made-up transcripts; Apple's speech model never runs and nothing is
/// downloaded.
final class TranscribeTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("TranscribeTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    /// A file added right after Stop, while the last one is still stopping, isn't left waiting.
    @MainActor
    func testAFileAddedWhileStoppingStillRuns() async throws {
        let models = FakeSpeechModels(supported: [Locale(identifier: "en-US")], installed: [Locale(identifier: "en-US")])
        let defaults = try XCTUnwrap(UserDefaults(suiteName: base.appendingPathComponent("defaults").path))
        let model = TranscribeModel(transcriber: FakeTranscriber(delay: .milliseconds(50)), models: models, defaults: defaults)
        model.add([base.appendingPathComponent("one.m4a")])
        while !model.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        model.stop()
        model.add([base.appendingPathComponent("two.m4a")])
        for _ in 0..<200 where model.jobs.last?.isFinished != true { try await Task.sleep(for: .milliseconds(20)) }
        guard case .done = model.jobs.last?.state else { return XCTFail("\(String(describing: model.jobs.last?.state))") }
    }

    func testCuesStayShortKeepEveryWordAndNeverCrossPhrases() {
        let cues = Subtitles.cues(FakeTranscriber.sample)
        XCTAssertEqual(cues.first?.lines, ["Welcome back to the show."])
        XCTAssertEqual(cues.last?.lines, ["Let's start."])
        // The long middle phrase is split, and each piece fits on two lines.
        XCTAssertGreaterThan(cues.count, 3)
        for cue in cues {
            XCTAssertLessThanOrEqual(cue.lines.count, 2)
            XCTAssertLessThanOrEqual(cue.lines.joined(separator: " ").count, Subtitles.lineLength * 2)
            XCTAssertLessThanOrEqual(cue.end - cue.start, Subtitles.longestCue)
        }
        for (cue, next) in zip(cues, cues.dropFirst()) {
            XCTAssertLessThanOrEqual(cue.end, next.start)
        }
        let heard = FakeTranscriber.sample.phrases.map(Transcript.join).joined(separator: " ")
        XCTAssertEqual(cues.map { $0.lines.joined(separator: " ") }.joined(separator: " "), heard)
    }

    func testSubRipFormat() {
        XCTAssertEqual(Subtitles.timestamp(3723.456), "01:02:03,456")
        XCTAssertEqual(Subtitles.timestamp(0), "00:00:00,000")
        let srt = Subtitles.srt([
            Subtitles.Cue(start: 0.4, end: 1.9, lines: ["Welcome back."]),
            Subtitles.Cue(start: 2.5, end: 4, lines: ["Two", "lines"]),
        ])
        XCTAssertEqual(srt, "1\n00:00:00,400 --> 00:00:01,900\nWelcome back.\n\n2\n00:00:02,500 --> 00:00:04,000\nTwo\nlines\n")
        XCTAssertEqual(Subtitles.wrap("Today we're looking at how to keep a Mac private"), ["Today we're looking at", "how to keep a Mac private"])
        XCTAssertEqual(Subtitles.wrap("Short one."), ["Short one."])
    }

    func testUntimedTextStaysWithTheWordBefore() {
        func timed(_ text: String, _ start: Double, _ end: Double) -> AttributedString {
            var piece = AttributedString(text)
            piece.audioTimeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTime(seconds: end, preferredTimescale: 600))
            return piece
        }
        let text = timed("Hello", 0, 0.5) + timed(" there", 0.5, 1) + AttributedString("!")
        XCTAssertEqual(LiveTranscriber.words(in: text), [TimedText(text: "Hello", start: 0, end: 0.5), TimedText(text: " there!", start: 0.5, end: 1)])
    }

    @MainActor
    func testWritesSubtitlesOrTextBesideTheFile() async throws {
        let recording = base.appendingPathComponent("Talk.m4a")
        try Data().write(to: recording)
        let model = try makeModel(installed: ["en-US"])

        XCTAssertEqual(model.add([recording, base.appendingPathComponent("Notes.txt")]), 1)
        await model.waitUntilDone()
        guard case .done(let subtitles, let count) = model.jobs.first?.state else { return XCTFail("\(String(describing: model.jobs.first?.state))") }
        XCTAssertEqual(subtitles.lastPathComponent, "Talk.srt")
        XCTAssertEqual(count, Subtitles.cues(FakeTranscriber.sample).count)
        XCTAssertTrue(try String(contentsOf: subtitles, encoding: .utf8).hasPrefix("1\n00:00:00,400 --> 00:00:01,900\nWelcome back to the show.\n"))

        // Another run never overwrites the first.
        model.add([recording])
        await model.waitUntilDone()
        guard case .done(let second, _) = model.jobs.last?.state else { return XCTFail() }
        XCTAssertEqual(second.lastPathComponent, "Talk 2.srt")

        model.format = .text
        model.add([recording])
        await model.waitUntilDone()
        guard case .done(let text, let lines) = model.jobs.last?.state else { return XCTFail() }
        XCTAssertEqual(text.lastPathComponent, "Talk.txt")
        XCTAssertEqual(lines, 3)
        XCTAssertEqual(try String(contentsOf: text, encoding: .utf8).split(separator: "\n").first, "Welcome back to the show.")
    }

    @MainActor
    func testFilesWaitForTheLanguageUntilItsDownloaded() async throws {
        let video = base.appendingPathComponent("Interview.mov")
        let silent = base.appendingPathComponent("Silent Clip.mov")
        try Data().write(to: video)
        try Data().write(to: silent)
        let model = try makeModel(installed: [])

        model.add([video, silent])
        await model.waitUntilDone()
        XCTAssertFalse(model.isLanguageInstalled)
        XCTAssertEqual(model.jobs.map(\.state), [.waiting, .waiting])

        model.installLanguage()
        await model.waitUntilDone()
        XCTAssertTrue(model.isLanguageInstalled)
        guard case .done(let output, _) = model.jobs[0].state else { return XCTFail("\(model.jobs[0].state)") }
        XCTAssertEqual(output.lastPathComponent, "Interview.srt")
        XCTAssertEqual(model.jobs[1].state, .failed(String(localized: "This file has no sound.")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appendingPathComponent("Silent Clip.srt").path))
    }

    func testPicksTheMacsOwnLanguage() {
        let languages = ["de-DE", "en-GB", "en-US", "fr-FR"]
        XCTAssertEqual(TranscribeModel.closest(to: Locale(identifier: "en_US"), in: languages), "en-US")
        XCTAssertEqual(TranscribeModel.closest(to: Locale(identifier: "fr_CA"), in: languages), "fr-FR")
        XCTAssertNil(TranscribeModel.closest(to: Locale(identifier: "ja_JP"), in: languages))
    }

    @MainActor
    private func makeModel(installed: [String]) throws -> TranscribeModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: base.appendingPathComponent("defaults").path))
        defaults.set("en-US", forKey: TranscribeModel.languageKey)
        let models = FakeSpeechModels(supported: ["en-US", "fr-FR"].map { Locale(identifier: $0) }, installed: installed.map { Locale(identifier: $0) })
        return TranscribeModel(transcriber: FakeTranscriber(delay: .zero), models: models, defaults: defaults)
    }
}
