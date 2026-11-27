import AppKit
import CoreText
import PDFKit
import XCTest
@testable import Sammy

/// Making a made-up scan searchable; PDFKit reads it with Vision on this Mac.
final class SearchableTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("SearchableTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    @MainActor
    func testScansGetTextAndSearchablePDFsAreLeftAlone() async throws {
        let vision = VisionTestLock()
        defer { vision.release() }
        let scan = base.appendingPathComponent("Scan.pdf")
        try Self.scan(saying: "INVOICE TOTAL", to: scan)
        XCTAssertEqual(SearchablePDF.scannedPages(in: try XCTUnwrap(PDFDocument(url: scan))), 1)

        let model = SearchableModel()
        XCTAssertEqual(model.add([scan, base.appendingPathComponent("Notes.txt")]), 1)
        await model.waitUntilDone()
        guard case .done(let copy, let pages) = model.jobs.first?.state else { return XCTFail("\(String(describing: model.jobs.first?.state))") }
        XCTAssertEqual(copy.lastPathComponent, "Scan (Searchable).pdf")
        XCTAssertEqual(pages, 1)
        let text = try XCTUnwrap(PDFDocument(url: copy)?.page(at: 0)?.string)
        XCTAssertTrue(text.localizedCaseInsensitiveContains("invoice total"), text)

        model.add([copy])
        await model.waitUntilDone()
        XCTAssertEqual(model.jobs.last?.state, .alreadySearchable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appendingPathComponent("Scan (Searchable) (Searchable).pdf").path))
    }

    /// A one-page PDF that's only a picture of big black text, like a scan.
    private static func scan(saying text: String, to url: URL) throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 1240, height: 1754, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1240, height: 1754))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 90, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font, .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]))
        context.textPosition = CGPoint(x: 120, y: 1400)
        CTLineDraw(line, context)
        let image = NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: NSSize(width: 595, height: 842))
        let document = PDFDocument()
        document.insert(try XCTUnwrap(PDFPage(image: image)), at: 0)
        XCTAssertTrue(document.write(to: url))
    }
}
