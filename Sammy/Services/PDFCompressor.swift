import Foundation
import PDFKit
import Quartz

/// Makes a PDF smaller the way Preview's Reduce File Size does: PDFKit saves it through a
/// Quartz filter that scales the pictures inside and saves them as JPEG. Text, drawings, links,
/// and the page count stay. A PDF with a password is left alone, since saving it again would
/// drop the protection.
nonisolated enum PDFCompressor {
    enum Failure: LocalizedError, Equatable {
        case exists
        case unreadable
        case protected
        case unwritable

        var errorDescription: String? {
            switch self {
            case .exists: String(localized: "A file with that name is already there.")
            case .unreadable: String(localized: "macOS can't read this PDF.")
            case .protected: String(localized: "This PDF has a password, so Sammy leaves it as it is.")
            case .unwritable: String(localized: "Sammy couldn't write the smaller PDF.")
            }
        }
    }

    /// Compresses `source` into `destination`, which must not exist yet. A run that fails
    /// leaves nothing behind.
    @concurrent
    static func compress(_ source: URL, to destination: URL, settings: PDFSettings) async throws {
        // Checked first, so cleaning up after a failure never removes someone else's file.
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw Failure.exists }
        do {
            try write(source, to: destination, settings: settings)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private static func write(_ source: URL, to destination: URL, settings: PDFSettings) throws {
        guard let document = PDFDocument(url: source), document.pageCount > 0 else { throw Failure.unreadable }
        guard !document.isEncrypted else { throw Failure.protected }
        guard let filter = QuartzFilter(properties: PDFMath.filterProperties(settings.quality)),
              document.write(to: destination, withOptions: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter])
        else { throw Failure.unwritable }
    }
}
