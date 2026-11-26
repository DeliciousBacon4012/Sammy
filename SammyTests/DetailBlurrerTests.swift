import AppKit
import Vision
import XCTest
@testable import Sammy

final class DetailBlurrerTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyBlur-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A white picture with three lines of black text, like a screenshot of a message.
    private func screenshot(_ lines: [String]) throws -> URL {
        let size = NSSize(width: 900, height: 120 * lines.count)
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor.white.setFill()
            rect.fill()
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: NSPoint(x: 30, y: 30 + index * 120), withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
            }
            return true
        }
        let url = folder.appendingPathComponent("Shot.png")
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try rep.representation(using: .png, properties: [:])!.write(to: url)
        return url
    }

    func testFindsPrivateText() {
        let found = DetailBlurrer.matches(in: "Write to jane.doe@example.com or call (415) 555-0132, see apple.com")
        XCTAssertEqual(found.map(\.kind), [.email, .phone])
        XCTAssertTrue(DetailBlurrer.matches(in: "Meeting at 3 about the budget").isEmpty)
    }

    /// The email and phone lines are covered and can't be read again; the plain line stays.
    func testCoversTextInPictures() throws {
        let source = try screenshot(["Lunch is at noon", "jane.doe@example.com", "Call (415) 555-0132"])
        let destination = folder.appendingPathComponent("Shot (Blurred).png")
        let covered = try DetailBlurrer.blurImage(at: source, to: destination)
        XCTAssertEqual(Set(covered.map(\.kind)), [.email, .phone])

        let result = try XCTUnwrap(CGImageSourceCreateWithURL(destination as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let request = VNRecognizeTextRequest()
        try VNImageRequestHandler(cgImage: result).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        XCTAssertTrue(text.contains("Lunch"), text)
        XCTAssertFalse(text.contains("example"), text)
        XCTAssertFalse(text.contains("555"), text)
    }

    func testRefusesWhatIsNotAPicture() throws {
        let file = folder.appendingPathComponent("notes.png")
        try Data("not a picture".utf8).write(to: file)
        XCTAssertThrowsError(try DetailBlurrer.blurImage(at: file, to: folder.appendingPathComponent("out.png")))
    }
}
