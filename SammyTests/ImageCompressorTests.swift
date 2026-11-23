import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Sammy

@MainActor
final class ImageCompressorTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyImage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testFormatsAndNames() {
        XCTAssertEqual(ImageMath.outputType(for: .png, format: .original), .png)
        XCTAssertEqual(ImageMath.outputType(for: .heif, format: .original), .heic)
        XCTAssertEqual(ImageMath.outputType(for: UTType("org.webmproject.webp"), format: .original), .jpeg, "macOS can't write WebP")
        XCTAssertEqual(ImageMath.outputType(for: .png, format: .heic), .heic)
        let photo = URL(fileURLWithPath: "/tmp/IMG_0001.JPG")
        XCTAssertEqual(ImageMath.pathExtension(for: photo, format: .original), "JPG", "Kept as it was typed")
        XCTAssertEqual(ImageMath.pathExtension(for: photo, format: .jpeg), "JPG")
        XCTAssertEqual(ImageMath.pathExtension(for: photo, format: .heic), "heic")
        XCTAssertEqual(ImageMath.pathExtension(for: URL(fileURLWithPath: "/tmp/a.webp"), format: .original), "jpg")
        XCTAssertEqual(ImageMath.pathExtension(for: URL(fileURLWithPath: "/tmp/scan.tif"), format: .original), "tif")
    }

    /// A camera's JPEG comes out smaller, upright as before, with its date but without its
    /// location or camera, in the properties and in XMP.
    func testLeavesOutLocationAndCamera() async throws {
        let source = try makePhoto(named: "photo.jpg")
        let output = folder.appendingPathComponent("photo small.jpg")
        try await ImageCompressor.compress(source, to: output, settings: ImageSettings())

        XCTAssertLessThan(try size(of: output), try size(of: source) * 3 / 4)
        let properties = try readProperties(output)
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 1200)
        XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 6)
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary])
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        XCTAssertNil(tiff[kCGImagePropertyTIFFMake])
        XCTAssertNil(tiff[kCGImagePropertyTIFFModel])
        let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        XCTAssertNil(exif[kCGImagePropertyExifLensModel])
        XCTAssertNil(exif[kCGImagePropertyExifBodySerialNumber])
        XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal] as? String, "2025:06:01 10:00:00")
        let iptc = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any] ?? [:]
        XCTAssertNil(iptc[kCGImagePropertyIPTCCity])
        let tags = try metadataTags(output)
        XCTAssertFalse(tags.contains { $0.contains("GPS") || $0.contains("Make") || $0.contains("Model") || $0.contains("Serial") || $0.contains("City") }, "\(tags)")
    }

    /// With both switches off, the location and camera stay.
    func testKeepsDetailsWhenAsked() async throws {
        let source = try makePhoto(named: "photo.jpg")
        let output = folder.appendingPathComponent("kept.jpg")
        try await ImageCompressor.compress(source, to: output, settings: ImageSettings(removesLocation: false, removesCameraDetails: false))
        let properties = try readProperties(output)
        XCTAssertNotNil(properties[kCGImagePropertyGPSDictionary])
        XCTAssertEqual((properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] as? String, "iPhone 17 Pro")
    }

    /// The longer side comes down to the limit, keeping the shape, and is never raised.
    func testScalesDown() async throws {
        let source = try makePhoto(named: "photo.jpg")
        let small = folder.appendingPathComponent("small.jpg")
        try await ImageCompressor.compress(source, to: small, settings: ImageSettings(maxLongSide: 600))
        var properties = try readProperties(small)
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 600)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 400)

        let same = folder.appendingPathComponent("same.jpg")
        try await ImageCompressor.compress(source, to: same, settings: ImageSettings(maxLongSide: 3840))
        properties = try readProperties(same)
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 1200)
    }

    /// Each format by its extension: HEIC, PNG, and TIFF with LZW. See-through parts turn white in JPEG.
    func testFormats() async throws {
        let source = try makePhoto(named: "photo.jpg")
        for (name, type) in [("a.heic", UTType.heic), ("a.png", .png), ("a.tiff", .tiff)] {
            let output = folder.appendingPathComponent(name)
            try await ImageCompressor.compress(source, to: output, settings: ImageSettings())
            let image = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(image) as String?, type.identifier)
        }
        let tiff = try readProperties(folder.appendingPathComponent("a.tiff"))[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFCompression] as? Int, 5)

        let clear = try makePhoto(named: "clear.png", type: .png, transparent: true)
        let flat = folder.appendingPathComponent("clear.jpg")
        try await ImageCompressor.compress(clear, to: flat, settings: ImageSettings())
        let pixel = try firstPixel(flat)
        XCTAssertGreaterThan(pixel, 240, "White, not black")
    }

    /// An HDR HEIC keeps its gain map, scaled with the picture.
    func testKeepsHDRGainMap() async throws {
        let source = try makeHDR(named: "hdr.heic")
        let output = folder.appendingPathComponent("hdr small.heic")
        try await ImageCompressor.compress(source, to: output, settings: ImageSettings(maxLongSide: 400))
        let image = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
        XCTAssertNotNil(CGImageSourceCopyAuxiliaryDataInfoAtIndex(image, 0, kCGImageAuxiliaryDataTypeISOGainMap))
        XCTAssertEqual(try readProperties(output)[kCGImagePropertyPixelWidth] as? Int, 400)
    }

    func testFailures() async throws {
        let source = try makePhoto(named: "photo.jpg")
        let taken = folder.appendingPathComponent("taken.jpg")
        try Data("keep me".utf8).write(to: taken)
        await assertThrows(.exists) { try await ImageCompressor.compress(source, to: taken, settings: ImageSettings()) }
        XCTAssertEqual(try String(contentsOf: taken, encoding: .utf8), "keep me")

        let notAPicture = folder.appendingPathComponent("notes.jpg")
        try Data("just text".utf8).write(to: notAPicture)
        let output = folder.appendingPathComponent("notes small.jpg")
        await assertThrows(.unreadable) { try await ImageCompressor.compress(notAPicture, to: output, settings: ImageSettings()) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "Nothing left behind")
        await assertThrows(.unwritable) { try await ImageCompressor.compress(source, to: self.folder.appendingPathComponent("a.webp"), settings: ImageSettings()) }
    }

    // MARK: - Pictures

    /// A 1200 x 800 picture of noise, turned (orientation 6), saved at the best quality with a
    /// location, a camera, a city, and XMP that repeats them, as a phone would.
    private func makePhoto(named name: String, type: UTType = .jpeg, transparent: Bool = false) throws -> URL {
        let width = 1200, height = 800
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: (transparent ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue
        ))
        if !transparent {
            let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            var generator = SystemRandomNumberGenerator()
            for index in 0..<(context.bytesPerRow * height) {
                pixels[index] = UInt8.random(in: 0...255, using: &generator) & 0xF0 | UInt8(index % 13)
            }
        }
        let image = try XCTUnwrap(context.makeImage())
        let url = folder.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        let metadata = CGImageMetadataCreateMutable()
        for (path, value) in [("exif:GPSLatitude", "40,26.7N"), ("tiff:Make", "Apple"), ("tiff:Model", "iPhone 17 Pro"), ("photoshop:City", "Pittsburgh")] {
            CGImageMetadataSetValueWithPath(metadata, nil, path as CFString, value as CFString)
        }
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.44, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 79.99, kCGImagePropertyGPSLongitudeRef: "W"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: "iPhone 17 Pro",
                                             kCGImagePropertyTIFFSoftware: "26.1"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifLensModel: "iPhone 17 Pro back camera", kCGImagePropertyExifBodySerialNumber: "ABC123",
                                             kCGImagePropertyExifDateTimeOriginal: "2025:06:01 10:00:00"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: "Pittsburgh"],
            kCGImageDestinationLossyCompressionQuality: 1.0,
        ]
        CGImageDestinationAddImageAndMetadata(destination, image, metadata, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    /// An HDR HEIC with an ISO gain map: a gradient going past white.
    private func makeHDR(named name: String) throws -> URL {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 800, height: 600, bitsPerComponent: 16, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        ))
        let gradient = try XCTUnwrap(CGGradient(colorSpace: space, colorComponents: [0.1, 0.2, 0.4, 1, 4, 3, 1.5, 1], locations: [0, 1], count: 2))
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 800, y: 600), options: [])
        let url = folder.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImageDestinationEncodeRequest: kCGImageDestinationEncodeToISOGainmap] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let image = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertNotNil(CGImageSourceCopyAuxiliaryDataInfoAtIndex(image, 0, kCGImageAuxiliaryDataTypeISOGainMap), "The source has a gain map")
        return url
    }

    // MARK: - Reading

    private func size(of url: URL) throws -> Int {
        try XCTUnwrap(url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
    }

    private func readProperties(_ url: URL) throws -> [CFString: Any] {
        let image = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any])
    }

    /// Every tag ImageIO sees, XMP included.
    private func metadataTags(_ url: URL) throws -> [String] {
        let image = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        guard let metadata = CGImageSourceCopyMetadataAtIndex(image, 0, nil) else { return [] }
        var tags: [String] = []
        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, [kCGImageMetadataEnumerateRecursively: true] as CFDictionary) { path, _ in
            tags.append(path as String)
            return true
        }
        return tags
    }

    /// The red value of the top-left pixel, drawn into 8-bit sRGB.
    private func firstPixel(_ url: URL) throws -> UInt8 {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = try XCTUnwrap(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel[0]
    }

    private func assertThrows(_ expected: ImageCompressor.Failure, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("Didn't throw", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? ImageCompressor.Failure, expected, file: file, line: line)
        }
    }
}
