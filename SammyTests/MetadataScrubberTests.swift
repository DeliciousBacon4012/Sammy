import AVFoundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import Sammy

@MainActor
final class MetadataScrubberTests: XCTestCase {
    private var folder: URL!
    /// Strings that give the picture away, written into each test picture.
    private let secrets = ["New York", "Jane Doe", "iPhone 17 Pro", "SN-4815", "Lens X9"]

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyScrub-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Place, device, and person are gone from the details and from the file's bytes; the
    /// orientation and date taken stay; JPEG and HEIC keep the very same picture.
    func testScrubsEachFormat() async throws {
        for type in [UTType.jpeg, .heic, .png, .tiff] {
            let source = try makePicture(type)
            let destination = folder.appendingPathComponent("clean.\(type.preferredFilenameExtension ?? "img")")
            try await MetadataScrubber.scrubImage(source, to: destination)

            let image = try XCTUnwrap(CGImageSourceCreateWithURL(destination as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(image) as String?, type.identifier, "Same format")
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any])
            let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
            let iptc = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any]
            XCTAssertNil(properties[kCGImagePropertyGPSDictionary], "\(type) location")
            XCTAssertNil(tiff?[kCGImagePropertyTIFFModel], "\(type) camera")
            XCTAssertNil(tiff?[kCGImagePropertyTIFFArtist], "\(type) author")
            XCTAssertNil(exif?[kCGImagePropertyExifBodySerialNumber], "\(type) serial")
            XCTAssertNil(iptc?[kCGImagePropertyIPTCCity], "\(type) city")
            XCTAssertNil(iptc?[kCGImagePropertyIPTCByline], "\(type) byline")
            XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 6, "\(type) orientation")
            XCTAssertEqual(exif?[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:11:01 10:00:00", "\(type) date taken")

            let bytes = try Data(contentsOf: destination)
            for secret in secrets {
                XCTAssertNil(bytes.range(of: Data(secret.utf8)), "\(type) still has \(secret)")
            }
            if type == .jpeg || type == .heic || type == .png || type == .tiff {
                XCTAssertEqual(try pixels(destination), try pixels(source), "\(type) shows the same picture")
            }
        }
    }

    func testUnreadable() async throws {
        let text = folder.appendingPathComponent("note.jpg")
        try Data("not a picture".utf8).write(to: text)
        do {
            try await MetadataScrubber.scrubImage(text, to: folder.appendingPathComponent("out.jpg"))
            XCTFail("Not a picture")
        } catch {
            XCTAssertEqual(error as? MetadataScrubber.Failure, .unreadable)
        }
        XCTAssertTrue(MetadataScrubber.isPrivate("exif:GPSLatitude"))
        XCTAssertTrue(MetadataScrubber.isPrivate("aux:SerialNumber"))
        XCTAssertFalse(MetadataScrubber.isPrivate("exif:DateTimeOriginal"))
        XCTAssertFalse(MetadataScrubber.isPrivate("tiff:Orientation"))
    }

    /// A video loses its place, phone, software, and author without being re-encoded.
    func testScrubsVideo() async throws {
        let source = try await makeVideo()
        let destination = folder.appendingPathComponent("clean.mov")
        try await MetadataScrubber.scrubVideo(source, to: destination)

        let asset = AVURLAsset(url: destination)
        let identifiers = try await asset.load(.metadata).compactMap(\.identifier)
        for identifier in [AVMetadataIdentifier.quickTimeMetadataLocationISO6709, .quickTimeMetadataMake, .quickTimeMetadataModel,
                           .quickTimeMetadataSoftware, .quickTimeMetadataAuthor] {
            XCTAssertFalse(identifiers.contains(identifier), "\(identifier.rawValue)")
        }
        let bytes = try Data(contentsOf: destination)
        for secret in ["+40.7128-074.0060", "iPhone 17 Pro", "Jane Doe"] {
            XCTAssertNil(bytes.range(of: Data(secret.utf8)), "Still has \(secret)")
        }
        let original = try await AVURLAsset(url: source).load(.duration)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, original.seconds, accuracy: 0.01)
        let track = try await XCTUnwrapAsync(await asset.loadTracks(withMediaType: .video).first)
        let format = try await XCTUnwrapAsync(await track.load(.formatDescriptions).first)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), kCMVideoCodecType_H264, "Copied, not re-encoded")
    }

    /// Older cameras and Android phones write the place, phone, and author under other names,
    /// which are left out too; the title stays.
    func testScrubsVideoWithOlderNames() async throws {
        let older = try await makeVideo("older.mov", metadata: [
            .quickTimeUserDataLocationISO6709: "+40.7128-074.0060/", .quickTimeUserDataMake: "Samsung",
            .quickTimeUserDataModel: "iPhone 17 Pro", .quickTimeUserDataSoftware: "Secret Editor 9",
            .quickTimeUserDataAuthor: "Jane Doe", .quickTimeUserDataFullName: "Trip",
        ])
        let phone = try await makeVideo("phone.mp4", type: .mp4, metadata: [
            .identifier3GPUserDataLocation: "New York", .iTunesMetadataArtist: "Jane Doe",
            .iTunesMetadataEncodingTool: "Secret Editor 9", .iTunesMetadataSongName: "iPhone 17 Pro",
        ])
        let untitled = try await makeVideo("untitled.mov", metadata: [
            .quickTimeUserDataLocationISO6709: "+40.7128-074.0060/", .quickTimeUserDataComment: "Samsung", .quickTimeUserDataArtist: "Jane Doe",
        ])
        for source in [older, phone, untitled] {
            let destination = folder.appendingPathComponent("clean-\(source.lastPathComponent)")
            try await MetadataScrubber.scrubVideo(source, to: destination)
            let bytes = try Data(contentsOf: destination)
            for secret in ["+40.7128-074.0060", "Samsung", "Secret Editor", "Jane Doe", "New York"] {
                XCTAssertNil(bytes.range(of: Data(secret.utf8)), "\(source.lastPathComponent) still has \(secret)")
            }
        }
    }

    /// The title and the date it was made are the only names a video keeps.
    func testKeepsAVideosTitle() async throws {
        let source = try await makeVideo("older.mov", metadata: [.quickTimeUserDataFullName: "Trip", .quickTimeUserDataMake: "Samsung"])
        let destination = folder.appendingPathComponent("clean.mov")
        try await MetadataScrubber.scrubVideo(source, to: destination)
        let items = try await AVURLAsset(url: destination).load(.metadata)
        XCTAssertFalse(items.contains { $0.commonKey == .commonKeyMake })
        let data = try Data(contentsOf: destination)
        XCTAssertNotNil(data.range(of: Data("Trip".utf8)))
    }

    /// A PDF loses its author, creator, and keywords; pages and title stay; a locked one is refused.
    func testScrubsPDF() async throws {
        let source = folder.appendingPathComponent("report.pdf")
        var box = CGRect(x: 0, y: 0, width: 200, height: 100)
        let context = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &box, [
            kCGPDFContextAuthor: "Jane Doe", kCGPDFContextCreator: "Secret Editor 9",
            kCGPDFContextKeywords: "Project Falcon", kCGPDFContextTitle: "Quarterly",
        ] as CFDictionary))
        context.beginPDFPage(nil)
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(box.insetBy(dx: 20, dy: 20))
        context.endPDFPage()
        context.closePDF()
        XCTAssertEqual(PDFDocument(url: source)?.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String, "Jane Doe")

        let destination = folder.appendingPathComponent("clean.pdf")
        try await MetadataScrubber.scrubPDF(source, to: destination)
        let document = try XCTUnwrap(PDFDocument(url: destination))
        XCTAssertEqual(document.pageCount, 1)
        let attributes = document.documentAttributes ?? [:]
        XCTAssertNil(attributes[PDFDocumentAttribute.authorAttribute])
        XCTAssertNil(attributes[PDFDocumentAttribute.keywordsAttribute])
        XCTAssertNotEqual(attributes[PDFDocumentAttribute.creatorAttribute] as? String, "Secret Editor 9")
        XCTAssertEqual(attributes[PDFDocumentAttribute.titleAttribute] as? String, "Quarterly")
        let bytes = try Data(contentsOf: destination)
        for secret in ["Jane Doe", "Secret Editor", "Falcon"] {
            XCTAssertNil(bytes.range(of: Data(secret.utf8)), "Still has \(secret)")
            XCTAssertNil(bytes.range(of: secret.data(using: .utf16BigEndian)!), "Still has \(secret) as UTF-16")
        }

        let locked = folder.appendingPathComponent("locked.pdf")
        let lockedDocument = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertTrue(lockedDocument.write(to: locked, withOptions: [.userPasswordOption: "pw", .ownerPasswordOption: "pw"]))
        do {
            try await MetadataScrubber.scrubPDF(locked, to: folder.appendingPathComponent("out.pdf"))
            XCTFail("A locked PDF is refused")
        } catch {
            XCTAssertEqual(error as? MetadataScrubber.Failure, .locked)
        }
    }

    /// Remove Details: files start at once, copies go beside as "(Clean)", other files are
    /// left out, a locked PDF says why, and Replace Originals gives the copy the original's name.
    func testScrubModel() async throws {
        defer { UserDefaults.standard.removeObject(forKey: ScrubModel.replacesKey) }
        UserDefaults.standard.removeObject(forKey: ScrubModel.replacesKey)
        let picture = try makePicture(.jpeg)
        let note = folder.appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: note)
        let locked = folder.appendingPathComponent("locked.pdf")
        var box = CGRect(x: 0, y: 0, width: 100, height: 100)
        let context = try XCTUnwrap(CGContext(locked as CFURL, mediaBox: &box, [kCGPDFContextUserPassword: "pw", kCGPDFContextOwnerPassword: "pw"] as CFDictionary))
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()

        let trash = FakeTrash(folder: folder.appendingPathComponent("Trash"))
        let model = ScrubModel(trash: trash)
        XCTAssertEqual(model.add([picture, note, locked]), 2, "Not a picture, video, or PDF")
        await model.waitUntilDone()
        XCTAssertEqual(model.jobs[0].state, .done(folder.appendingPathComponent("source (Clean).jpeg")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: picture.path), "The original stays")
        guard case .failed(let reason) = model.jobs[1].state else { return XCTFail("A locked PDF fails") }
        XCTAssertTrue(reason.contains("password"))
        XCTAssertEqual(model.doneCount, 1)
        XCTAssertEqual(model.failedCount, 1)

        model.clearFinished()
        model.replacesOriginals = true
        model.add([picture])
        await model.waitUntilDone()
        XCTAssertEqual(model.jobs[0].state, .done(picture), "The copy takes the original's name")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.folder.path).count, 1, "The original is in the Trash")
        XCTAssertNil(try Data(contentsOf: picture).range(of: Data(secrets[2].utf8)), "And it's the clean one")
        XCTAssertTrue(ScrubModel(trash: trash).replacesOriginals, "Kept between launches")
    }

    // MARK: - Helpers

    private func XCTUnwrapAsync<T>(_ value: T?) async throws -> T { try XCTUnwrap(value) }

    /// A one-second clip with a place, a phone, software, an author, a title, and a date.
    private func makeVideo(_ name: String = "trip.mov", type: AVFileType = .mov, metadata: [AVMetadataIdentifier: String]? = nil) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: type)
        func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            return item
        }
        writer.metadata = [
            item(.quickTimeMetadataLocationISO6709, "+40.7128-074.0060/"), item(.quickTimeMetadataMake, "Apple"),
            item(.quickTimeMetadataModel, "iPhone 17 Pro"), item(.quickTimeMetadataSoftware, "26.1"),
            item(.quickTimeMetadataAuthor, "Jane Doe"), item(.quickTimeMetadataTitle, "Trip"),
        ]
        if let metadata { writer.metadata = metadata.map { item($0.key, $0.value) } }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 90])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 90,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
            XCTAssertTrue(adaptor.append(try XCTUnwrap(buffer), withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        let bytes = try Data(contentsOf: url)
        for secret in metadata.map({ Array($0.values) }) ?? ["iPhone 17 Pro"] where secret != "New York" {
            XCTAssertNotNil(bytes.range(of: Data(secret.utf8)), "The test clip has its secrets")
        }
        return url
    }

    /// A small picture with a place, a phone, a serial number, a lens, and an author in it.
    private func makePicture(_ type: UTType) throws -> URL {
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        context.setFillColor(red: 0.9, green: 0.3, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 8, y: 8, width: 20, height: 12))
        let image = try XCTUnwrap(context.makeImage())
        let url = folder.appendingPathComponent("source.\(type.preferredFilenameExtension ?? "img")")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.7, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 74.0, kCGImagePropertyGPSLongitudeRef: "W"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: secrets[2], kCGImagePropertyTIFFArtist: secrets[1]],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifBodySerialNumber: secrets[3], kCGImagePropertyExifLensModel: secrets[4],
                                             kCGImagePropertyExifDateTimeOriginal: "2026:11:01 10:00:00"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: secrets[0], kCGImagePropertyIPTCByline: [secrets[1]]],
            kCGImagePropertyOrientation: 6,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let bytes = try Data(contentsOf: url)
        XCTAssertNotNil(bytes.range(of: Data(secrets[2].utf8)), "The test picture has its secrets")
        return url
    }

    private func pixels(_ url: URL) throws -> Data {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return try XCTUnwrap(image.dataProvider?.data as Data?)
    }
}
