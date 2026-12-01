import PDFKit
import Vision
import XCTest
@testable import Sammy

/// The small rules the Files tools share: reading text files, joining wrapped lines, where copies
/// go, and which Vision errors are worth trying again.
final class FileToolsTests: XCTestCase {
    func testTextFilesDecodeFromUTF16AndWindowsLineEndings() throws {
        let text = "1\r\n00:00:01,000 --> 00:00:02,000\r\nCafé\r\n"
        let little = try XCTUnwrap(text.data(using: .utf16LittleEndian))
        let big = try XCTUnwrap(text.data(using: .utf16BigEndian))
        let littleEndian = Data([0xFF, 0xFE]) + little
        let bigEndian = Data([0xFE, 0xFF]) + big
        let utf8WithMark = Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)
        for data in [littleEndian, bigEndian, utf8WithMark, Data(text.utf8)] {
            XCTAssertEqual(TranslateModel.decode(data), "1\n00:00:01,000 --> 00:00:02,000\nCafé\n")
        }
    }

    func testWrappedLinesJoinButSentencesAndListsKeepTheirBreaks() {
        XCTAssertEqual(TranslateModel.unwrap("The museum is closed because\nthe staff clean it."), "The museum is closed because the staff clean it.")
        XCTAssertEqual(TranslateModel.unwrap("Tickets:\nAdults pay ten.\nStudents pay five."), "Tickets:\nAdults pay ten.\nStudents pay five.")
        XCTAssertEqual(TranslateModel.unwrap("One line"), "One line")
    }

    func testCopiesBesideTheOriginalNeedNoNote() {
        let source = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Photo.jpg")
        XCTAssertEqual(OutputFolder.folder(for: source).standardizedFileURL.path, source.deletingLastPathComponent().standardizedFileURL.path)
        XCTAssertNil(OutputFolder.note(for: source.deletingLastPathComponent().appendingPathComponent("Photo (Cut Out).png"), source: source))
        XCTAssertNotNil(OutputFolder.note(for: URL.downloadsDirectory.appendingPathComponent("Photo (Cut Out).png"), source: source))
    }

    func testReadOnlyFoldersSendCopiesToDownloads() {
        // The root of the system volume can't be written to.
        XCTAssertEqual(OutputFolder.folder(for: URL(fileURLWithPath: "/System/Photo.jpg")), URL.downloadsDirectory)
    }

    func testOnlyBusyVisionErrorsAreTriedAgain() {
        XCTAssertFalse(VisionRetry.isBusy(NSError(domain: VNErrorDomain, code: VNErrorCode.invalidImage.rawValue)))
        XCTAssertFalse(VisionRetry.isBusy(NSError(domain: VNErrorDomain, code: VNErrorCode.invalidFormat.rawValue)))
        XCTAssertTrue(VisionRetry.isBusy(NSError(domain: VNErrorDomain, code: VNErrorCode.internalError.rawValue)))
        XCTAssertTrue(VisionRetry.isBusy(NSError(domain: "com.apple.e5rt", code: 1)))
    }
}
