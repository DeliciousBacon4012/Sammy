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

    @MainActor
    func testPasswordsAndBlankScans() async throws {
        let vision = VisionTestLock()
        defer { vision.release() }
        let scan = base.appendingPathComponent("Scan.pdf")
        try Self.scan(saying: "INVOICE TOTAL", to: scan)
        let document = try XCTUnwrap(PDFDocument(url: scan))
        // Opens freely but limits printing and copying: the copy keeps the same limits.
        let limited = base.appendingPathComponent("Limited.pdf")
        XCTAssertTrue(document.write(to: limited, withOptions: [.ownerPasswordOption: "owner", .accessPermissionsOption: 0]))
        // Needs a password to open at all.
        let locked = base.appendingPathComponent("Locked.pdf")
        XCTAssertTrue(document.write(to: locked, withOptions: [.userPasswordOption: "user", .ownerPasswordOption: "owner"]))
        let blank = base.appendingPathComponent("Blank.pdf")
        try Self.scan(saying: "", to: blank)

        let model = SearchableModel()
        model.add([limited, locked, blank])
        await model.waitUntilDone()
        guard case .done(let copy, 1) = model.jobs[0].state else { return XCTFail("\(model.jobs[0].state)") }
        let searchable = try XCTUnwrap(PDFDocument(url: copy))
        XCTAssertFalse(searchable.isLocked)
        XCTAssertFalse(searchable.allowsPrinting)
        XCTAssertFalse(searchable.allowsCopying)
        XCTAssertTrue(try XCTUnwrap(searchable.page(at: 0)?.string).localizedCaseInsensitiveContains("invoice total"))
        XCTAssertEqual(model.jobs[1].state, .failed(String(localized: "This PDF needs a password to open, so Sammy can't read it.")))
        XCTAssertEqual(model.jobs[2].state, .failed(String(localized: "Sammy found no text on its scanned pages, so no copy was made.")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appendingPathComponent("Blank (Searchable).pdf").path))
    }

    /// Links and the table of contents work in the copy as they did in the scan.
    @MainActor
    func testLinksAndContentsAreKept() async throws {
        let vision = VisionTestLock()
        defer { vision.release() }
        let scan = base.appendingPathComponent("Scan.pdf")
        try Self.scan(saying: "INVOICE TOTAL", to: scan)
        // Two scanned pages with a table of contents and a link from the first to the second. PDFKit
        // writes out only those that were already in the file, so Core Graphics makes them.
        let picture = try XCTUnwrap(PDFDocument(url: scan)?.page(at: 0))
        let book = base.appendingPathComponent("Book.pdf")
        var box = picture.bounds(for: .mediaBox)
        let context = try XCTUnwrap(CGContext(book as CFURL, mediaBox: &box, nil))
        CGPDFContextSetOutline(context, [kCGPDFOutlineChildren: [[kCGPDFOutlineTitle: "Chapter Two", kCGPDFOutlineDestination: 2] as [CFString: Any]]] as CFDictionary)
        for index in 0..<2 {
            context.beginPDFPage(nil)
            picture.draw(with: .mediaBox, to: context)
            if index == 0 { context.setDestination("next" as CFString, for: CGRect(x: 40, y: 100, width: 120, height: 20)) }
            if index == 1 { context.addDestination("next" as CFString, at: CGPoint(x: 0, y: box.height)) }
            context.endPDFPage()
        }
        context.closePDF()
        let document = try XCTUnwrap(PDFDocument(url: book))
        let page = try XCTUnwrap(document.page(at: 0))
        let web = PDFAnnotation(bounds: CGRect(x: 40, y: 60, width: 120, height: 20), forType: .link, withProperties: nil)
        web.url = URL(string: "https://example.com/terms")
        page.addAnnotation(web)
        let linked = base.appendingPathComponent("Linked.pdf"), copy = base.appendingPathComponent("Copy.pdf")
        XCTAssertTrue(document.write(to: linked))

        XCTAssertEqual(try SearchablePDF.make(linked, to: copy), 2)
        let result = try XCTUnwrap(PDFDocument(url: copy))
        let links = try XCTUnwrap(result.page(at: 0)).annotations.filter { $0.type == "Link" }
        let address = try XCTUnwrap(links.first { ($0.url ?? ($0.action as? PDFActionURL)?.url) != nil })
        XCTAssertEqual(address.url ?? (address.action as? PDFActionURL)?.url, web.url)
        XCTAssertEqual(address.bounds.midX, web.bounds.midX, accuracy: 2)
        XCTAssertEqual(address.bounds.midY, web.bounds.midY, accuracy: 2)
        let jump = try XCTUnwrap(links.first { $0.destination?.page != nil })
        XCTAssertEqual(jump.destination?.page.map(result.index(for:)), 1)
        XCTAssertEqual(jump.bounds.midY, 110, accuracy: 2)
        let entry = try XCTUnwrap(result.outlineRoot?.child(at: 0))
        XCTAssertEqual(entry.label, "Chapter Two")
        XCTAssertEqual(entry.destination?.page.map(result.index(for:)), 1)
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
