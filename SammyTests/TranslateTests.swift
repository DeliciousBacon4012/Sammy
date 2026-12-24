import CoreText
import UniformTypeIdentifiers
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

    /// A file added right after Stop, while the last one finishes, isn't left waiting.
    @MainActor
    func testAFileAddedWhileStoppingStillRuns() async throws {
        let model = try makeModel()
        let files = try ["One.txt", "Two.txt"].map { name in
            let url = base.appendingPathComponent(name)
            try "Hello".write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        model.add([files[0]])
        while !model.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        model.stop()
        model.add([files[1]])
        for _ in 0..<200 where model.jobs.last?.isFinished != true { try await Task.sleep(for: .milliseconds(20)) }
        guard case .done = model.jobs.last?.state else { return XCTFail("\(String(describing: model.jobs.last?.state))") }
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
    func testPicturesGetTheirTextCoveredAndWrittenAgain() async throws {
        let vision = VisionTestLock()
        defer { vision.release() }
        let sign = base.appendingPathComponent("Sign.png")
        try PictureText.write(try Self.picture(saying: "OPEN DAILY"), as: .png, to: sign)
        let blank = base.appendingPathComponent("Blank.png")
        try PictureText.write(try Self.picture(saying: nil), as: .png, to: blank)

        let reading = try PictureText.read(sign)
        XCTAssertEqual(reading.lines.map(\.text), ["OPEN DAILY"])
        XCTAssertEqual(reading.type, .png)

        let model = try makeModel()
        XCTAssertEqual(model.add([sign, blank, base.appendingPathComponent("Loop.gif")]), 2)
        await model.waitUntilDone()
        guard case .done(let translated, let lines) = model.jobs[0].state else { return XCTFail("\(model.jobs[0].state)") }
        XCTAssertEqual(translated.lastPathComponent, "Sign.fr.png")
        XCTAssertEqual(lines, 1)
        let output = try PictureText.read(translated)
        XCTAssertEqual(output.image.width, reading.image.width)
        XCTAssertEqual(output.image.height, reading.image.height)
        XCTAssertNotEqual(output.lines.map(\.text), ["OPEN DAILY"])
        XCTAssertEqual(model.jobs[1].state, .failed(String(localized: "Sammy didn't find any text in this picture.")))
        XCTAssertEqual(PictureText.savable(UTType.webP), .png)
    }

    /// A white picture with big black text, or none.
    private static func picture(saying text: String?) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 900, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 900, height: 300))
        if let text {
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 96, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font, .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]))
            context.textPosition = CGPoint(x: 60, y: 110)
            CTLineDraw(line, context)
        }
        return try XCTUnwrap(context.makeImage())
    }

    @MainActor
    private func makeModel() throws -> TranslateModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: base.appendingPathComponent("defaults").path))
        defaults.set("fr", forKey: TranslateModel.targetKey)
        return TranslateModel(defaults: defaults, fake: FakeTranslator(target: "fr"), languages: ["en", "fr"])
    }
}
