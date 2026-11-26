import ImageIO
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

    // MARK: - Helpers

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
