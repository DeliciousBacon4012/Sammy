import AppKit
import CoreText
import Foundation
import PDFKit

/// Makes scanned PDFs searchable: Vision reads the text on every page that has none of its own,
/// on this Mac, and the copy carries it as invisible, selectable text over the scan, line by
/// line. Pages that already have text are copied as they are. (PDFKit's own option for this
/// writes no text for scanned pages, so Sammy does it.)
nonisolated enum SearchablePDF {
    enum Failure: Error {
        case unreadable
        /// It has a password, and saving it again would drop it.
        case locked
        /// Every page already has text.
        case alreadySearchable
        case unwritable
    }

    /// Pages with no text of their own, which are scanned or photographed ones.
    static func scannedPages(in document: PDFDocument) -> Int {
        (0..<document.pageCount).filter { isScanned(document.page(at: $0)) }.count
    }

    private static func isScanned(_ page: PDFPage?) -> Bool {
        (page?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Writes a searchable copy. Returns how many pages were read.
    @discardableResult
    static func make(_ source: URL, to destination: URL) throws -> Int {
        guard let document = PDFDocument(url: source) else { throw Failure.unreadable }
        guard !document.isEncrypted, !document.isLocked else { throw Failure.locked }
        guard scannedPages(in: document) > 0 else { throw Failure.alreadySearchable }
        var first = CGRect.zero
        guard let context = CGContext(destination as CFURL, mediaBox: &first, nil) else { throw Failure.unwritable }
        var read = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            // The page as it's shown, turned the way its rotation says.
            var box = CGRect(origin: .zero, size: page.rotation % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width))
            context.beginPDFPage([kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary)
            context.saveGState()
            page.draw(with: .mediaBox, to: context)
            context.restoreGState()
            if isScanned(page), let lines = try? readLines(of: page, size: box.size), !lines.isEmpty {
                for line in lines { drawInvisibly(line.text, in: line.box, size: box.size, context: context) }
                read += 1
            }
            context.endPDFPage()
        }
        context.closePDF()
        return read
    }

    /// The page drawn at about 300 dots per inch, read with Vision.
    private static func readLines(of page: PDFPage, size: CGSize) throws -> [PictureText.Line] {
        let scale = min(300.0 / 72, 4000 / max(size.width, size.height))
        let picture = page.thumbnail(of: NSSize(width: size.width * scale, height: size.height * scale), for: .mediaBox)
        guard let image = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        return try PictureText.recognize(image)
    }

    /// Text that can be searched and selected but isn't seen, stretched to cover the line.
    private static func drawInvisibly(_ text: String, in normalized: CGRect, size: CGSize, context: CGContext) {
        let box = CGRect(x: normalized.minX * size.width, y: normalized.minY * size.height, width: normalized.width * size.width, height: normalized.height * size.height)
        guard box.width > 1, box.height > 1 else { return }
        let font = CTFontCreateWithName("Helvetica" as CFString, box.height * 0.85, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font]))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        guard width > 0 else { return }
        context.saveGState()
        context.setTextDrawingMode(.invisible)
        context.textMatrix = CGAffineTransform(scaleX: box.width / width, y: 1)
        context.textPosition = CGPoint(x: box.minX, y: box.minY + box.height * 0.15)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
