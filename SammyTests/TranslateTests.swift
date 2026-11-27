import XCTest
@testable import Sammy

/// Translating subtitles and text with a made-up translator; Apple's Translation never runs.
final class TranslateTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("TranslateTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    func testSubRipKeepsTimingAndSkipsJunk() {
        let text = "\u{FEFF}1\r\n00:00:01,000 --> 00:00:02,500 X1:10 X2:20\r\n<i>Hello</i>\r\nthere\r\n\r\nNot a cue\r\n\r\n7\r\n00:00:03,000 --> 00:00:04,000\r\nBye.\r\n"
        let cues = SubRip.parse(text)
        XCTAssertEqual(cues, [
            SubRip.Cue(timing: "00:00:01,000 --> 00:00:02,500 X1:10 X2:20", lines: ["<i>Hello</i>", "there"]),
            SubRip.Cue(timing: "00:00:03,000 --> 00:00:04,000", lines: ["Bye."]),
        ])
        XCTAssertEqual(SubRip.write(cues), "1\n00:00:01,000 --> 00:00:02,500 X1:10 X2:20\n<i>Hello</i>\nthere\n\n2\n00:00:03,000 --> 00:00:04,000\nBye.\n")
    }

    @MainActor
    func testWritesTranslatedCopiesBesideTheOriginals() async throws {
        let subtitles = base.appendingPathComponent("Talk.srt")
        try "1\n00:00:00,400 --> 00:00:01,900\nWelcome back\nto the show.\n\n2\n00:00:02,000 --> 00:00:03,000\nBye.\n".write(to: subtitles, atomically: true, encoding: .utf8)
        let notes = base.appendingPathComponent("Notes.txt")
        try "First line\n\nThird line".write(to: notes, atomically: true, encoding: .utf8)
        let model = try makeModel()

        XCTAssertEqual(model.add([subtitles, notes, base.appendingPathComponent("Movie.mov")]), 2)
        await model.waitUntilDone()
        guard case .done(let translated, let cues) = model.jobs[0].state else { return XCTFail("\(model.jobs[0].state)") }
        XCTAssertEqual(translated.lastPathComponent, "Talk.fr.srt")
        XCTAssertEqual(cues, 2)
        XCTAssertEqual(try String(contentsOf: translated, encoding: .utf8), "1\n00:00:00,400 --> 00:00:01,900\n[fr] Welcome back to the show.\n\n2\n00:00:02,000 --> 00:00:03,000\n[fr] Bye.\n")

        guard case .done(let text, let lines) = model.jobs[1].state else { return XCTFail("\(model.jobs[1].state)") }
        XCTAssertEqual(text.lastPathComponent, "Notes.fr.txt")
        XCTAssertEqual(lines, 2)
        XCTAssertEqual(try String(contentsOf: text, encoding: .utf8), "[fr] First line\n\n[fr] Third line")

        // Another run never overwrites the first.
        model.add([subtitles])
        await model.waitUntilDone()
        guard case .done(let second, _) = model.jobs.last?.state else { return XCTFail() }
        XCTAssertEqual(second.lastPathComponent, "Talk 2.fr.srt")
    }

    @MainActor
    func testSubtitlesWithNoCuesFail() async throws {
        let empty = base.appendingPathComponent("Empty.srt")
        try "nothing here".write(to: empty, atomically: true, encoding: .utf8)
        let model = try makeModel()
        model.add([empty])
        await model.waitUntilDone()
        XCTAssertEqual(model.jobs.first?.state, .failed(String(localized: "Sammy couldn't find any subtitles in this file.")))
    }

    @MainActor
    private func makeModel() throws -> TranslateModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: base.appendingPathComponent("defaults").path))
        defaults.set("fr", forKey: TranslateModel.targetKey)
        return TranslateModel(defaults: defaults, fake: FakeTranslator(target: "fr"), languages: ["en", "fr"])
    }
}
