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
        /// It needs a password to open.
        case locked
        /// Every page already has text.
        case alreadySearchable
        /// Vision found no text on any scanned page.
        case noText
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
        // A PDF that opens without a password but limits printing or copying is fine: the copy
        // keeps the same limits.
        guard !document.isLocked else { throw Failure.locked }
        guard scannedPages(in: document) > 0 else { throw Failure.alreadySearchable }
        var first = CGRect.zero
        guard let context = CGContext(destination as CFURL, mediaBox: &first, limits(of: document)) else { throw Failure.unwritable }
        if let outline = outline(of: document) { CGPDFContextSetOutline(context, outline) }
        var read = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            // The page as it's shown: its crop box, turned the way its rotation says.
            let bounds = page.bounds(for: .cropBox)
            var box = CGRect(origin: .zero, size: page.rotation % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width))
            context.beginPDFPage([kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary)
            context.saveGState()
            page.draw(with: .cropBox, to: context)
            context.restoreGState()
            if isScanned(page), let lines = try? readLines(of: page, size: box.size), !lines.isEmpty {
                for line in lines { drawInvisibly(line.text, in: line.box, size: box.size, context: context) }
                read += 1
            }
            context.addDestination(destinationName(index) as CFString, at: CGPoint(x: 0, y: box.height))
            copyLinks(of: page, in: document, to: context)
            context.endPDFPage()
        }
        context.closePDF()
        guard read > 0 else {
            try? FileManager.default.removeItem(at: destination)
            throw Failure.noText
        }
        return read
    }

    private static func destinationName(_ page: Int) -> String { "page-\(page)" }

    /// Links to the web and to other pages work in the copy too, over the same words. Drawing a
    /// page copies only what it looks like.
    private static func copyLinks(of page: PDFPage, in document: PDFDocument, to context: CGContext) {
        let shown = page.transform(for: .cropBox)
        for link in page.annotations where link.type == "Link" {
            let area = link.bounds.applying(shown)
            if let url = link.url ?? (link.action as? PDFActionURL)?.url {
                context.setURL(url as CFURL, for: area)
            } else if let target = (link.destination ?? (link.action as? PDFActionGoTo)?.destination)?.page {
                let index = document.index(for: target)
                if index != NSNotFound { context.setDestination(destinationName(index) as CFString, for: area) }
            }
        }
    }

    /// The table of contents, down through every level.
    private static func outline(of document: PDFDocument) -> CFDictionary? {
        guard let root = document.outlineRoot, root.numberOfChildren > 0 else { return nil }
        func describe(_ item: PDFOutline) -> [CFString: Any] {
            var entry: [CFString: Any] = [kCGPDFOutlineTitle: item.label ?? ""]
            if let url = (item.action as? PDFActionURL)?.url {
                entry[kCGPDFOutlineDestination] = url
            } else if let target = (item.destination ?? (item.action as? PDFActionGoTo)?.destination)?.page {
                let index = document.index(for: target)
                // Core Graphics counts pages from 1.
                if index != NSNotFound { entry[kCGPDFOutlineDestination] = index + 1 }
            }
            let children = (0..<item.numberOfChildren).compactMap { item.child(at: $0) }.map { describe($0) }
            if !children.isEmpty { entry[kCGPDFOutlineChildren] = children }
            return entry
        }
        // Core Graphics leaves the whole list out when the root itself has a title.
        var contents = describe(root)
        contents[kCGPDFOutlineTitle] = nil
        return contents as CFDictionary
    }

    /// The original's limits on printing and copying, under an owner password nobody knows, as
    /// the original's is to whoever has the file. Nothing when it has none.
    private static func limits(of document: PDFDocument) -> CFDictionary? {
        guard document.isEncrypted, !document.allowsPrinting || !document.allowsCopying else { return nil }
        return [
            kCGPDFContextOwnerPassword: UUID().uuidString,
            kCGPDFContextAllowsPrinting: document.allowsPrinting,
            kCGPDFContextAllowsCopying: document.allowsCopying,
            kCGPDFContextEncryptionKeyLength: 128,
        ] as CFDictionary
    }

    /// The page drawn at about 300 dots per inch, read with Vision.
    private static func readLines(of page: PDFPage, size: CGSize) throws -> [PictureText.Line] {
        let scale = min(300.0 / 72, 4000 / max(size.width, size.height))
        let picture = page.thumbnail(of: NSSize(width: size.width * scale, height: size.height * scale), for: .cropBox)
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
