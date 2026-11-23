import CoreGraphics
import CoreText
import PDFKit
import XCTest
@testable import Sammy

@MainActor
final class PDFCompressorTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyPDF-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The pictures shrink; the pages and the text stay, still searchable. Smaller is smaller
    /// than Best.
    func testShrinksPicturesAndKeepsText() async throws {
        let source = try makeScan(named: "scan.pdf")
        var sizes: [PDFSettings.Quality: Int] = [:]
        for quality in PDFSettings.Quality.allCases {
            let output = folder.appendingPathComponent("scan \(quality.rawValue).pdf")
            try await PDFCompressor.compress(source, to: output, settings: PDFSettings(quality: quality))
            let document = try XCTUnwrap(PDFDocument(url: output))
            XCTAssertEqual(document.pageCount, 2)
            XCTAssertTrue(document.string?.contains("Page 2 of the Sammy test scan") ?? false, "Text stays text")
            sizes[quality] = try size(of: output)
        }
        let original = try size(of: source)
        XCTAssertLessThan(try XCTUnwrap(sizes[.balanced]), original / 4)
        XCTAssertLessThan(try XCTUnwrap(sizes[.smaller]), try XCTUnwrap(sizes[.best]))
    }

    func testFailures() async throws {
        let source = try makeScan(named: "scan.pdf")
        let taken = folder.appendingPathComponent("taken.pdf")
        try Data("keep me".utf8).write(to: taken)
        await assertThrows(.exists) { try await PDFCompressor.compress(source, to: taken, settings: PDFSettings()) }
        XCTAssertEqual(try String(contentsOf: taken, encoding: .utf8), "keep me")

        // Saving it again would drop the password.
        let locked = folder.appendingPathComponent("locked.pdf")
        let document = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertTrue(document.write(to: locked, withOptions: [.userPasswordOption: "open", .ownerPasswordOption: "owner"]))
        let lockedOutput = folder.appendingPathComponent("locked small.pdf")
        await assertThrows(.protected) { try await PDFCompressor.compress(locked, to: lockedOutput, settings: PDFSettings()) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockedOutput.path))

        let notAPDF = folder.appendingPathComponent("notes.pdf")
        try Data("just text".utf8).write(to: notAPDF)
        await assertThrows(.unreadable) { try await PDFCompressor.compress(notAPDF, to: self.folder.appendingPathComponent("notes small.pdf"), settings: PDFSettings()) }
    }

    /// The list's details: pages, the first page's size, and a thumbnail.
    func testDetails() async throws {
        let loaded = await MediaDetails.loadPDF(try makeScan(named: "scan.pdf"))
        let details = try XCTUnwrap(loaded)
        XCTAssertEqual(details.pages, 2)
        XCTAssertEqual(details.size, CGSize(width: 612, height: 792))
        XCTAssertEqual(details.thumbnail?.height, 160)
    }

    // MARK: - Helpers

    /// Two letter-size pages, each with a 1500-pixel picture of noise drawn full size and a
    /// line of real text, like a scan with OCR.
    private func makeScan(named name: String) throws -> URL {
        let side = 1500
        let bitmap = try XCTUnwrap(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let pixels = try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)
        var generator = SystemRandomNumberGenerator()
        for index in 0..<(bitmap.bytesPerRow * side) {
            pixels[index] = UInt8.random(in: 0...255, using: &generator) & 0xF0 | UInt8(index % 13)
        }
        let picture = try XCTUnwrap(bitmap.makeImage())

        let url = folder.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 18, nil)
        for page in 1...2 {
            context.beginPDFPage(nil)
            context.draw(picture, in: CGRect(x: 56, y: 200, width: 500, height: 500))
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Page \(page) of the Sammy test scan", attributes: [.font: font]))
            context.textPosition = CGPoint(x: 56, y: 120)
            CTLineDraw(line, context)
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    private func size(of url: URL) throws -> Int {
        try XCTUnwrap(url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
    }

    private func assertThrows(_ expected: PDFCompressor.Failure, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("Didn't throw", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? PDFCompressor.Failure, expected, file: file, line: line)
        }
    }
}
