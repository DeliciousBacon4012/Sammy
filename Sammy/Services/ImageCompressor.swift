import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Makes a picture smaller with ImageIO: re-encodes it as HEIC, JPEG, PNG, or TIFF, scales it
/// down, and leaves out location and camera details. The orientation, color profile, date taken,
/// and a HEIC's HDR gain map stay.
nonisolated enum ImageCompressor {
    enum Failure: LocalizedError, Equatable {
        case exists
        case unreadable
        case unwritable

        var errorDescription: String? {
            switch self {
            case .exists: String(localized: "A file with that name is already there.")
            case .unreadable: String(localized: "macOS can't read this picture.")
            case .unwritable: String(localized: "Sammy couldn't write the smaller picture.")
            }
        }
    }

    /// Compresses `source` into `destination`, which must not exist yet. The destination's
    /// extension picks the format (see `ImageMath.pathExtension`); `settings.format` isn't read
    /// here. A run that fails leaves nothing behind.
    @concurrent
    static func compress(_ source: URL, to destination: URL, settings: ImageSettings) async throws {
        // Checked first, so cleaning up after a failure never removes someone else's file.
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw Failure.exists }
        do {
            try write(source, to: destination, settings: settings)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private static func write(_ source: URL, to destination: URL, settings: ImageSettings) throws {
        guard let type = UTType(filenameExtension: destination.pathExtension),
              let writable = ImageMath.writableTypes.first(where: { type.conforms(to: $0) })
        else { throw Failure.unwritable }
        guard let image = CGImageSourceCreateWithURL(source as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(image) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any]
        else { throw Failure.unreadable }
        guard let output = CGImageDestinationCreateWithURL(destination as CFURL, writable.identifier as CFString, 1, nil) else {
            throw Failure.unwritable
        }
        CGImageDestinationAddImageFromSource(output, image, 0, options(for: writable, properties: properties, settings: settings) as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw Failure.unwritable }
    }

    /// What ImageIO changes on the way: quality, size, and the details to leave out. A key set
    /// to null is removed from the copy.
    private static func options(for type: UTType, properties: [CFString: Any], settings: ImageSettings) -> [CFString: Any] {
        let null = kCFNull as Any
        var options: [CFString: Any] = [kCGImageDestinationPreserveGainMap: true]
        var tiff: [CFString: Any] = [:]
        var exif: [CFString: Any] = [:]
        var iptc: [CFString: Any] = [:]
        if type == .heic || type == .jpeg {
            options[kCGImageDestinationLossyCompressionQuality] = ImageMath.compressionQuality(settings.quality)
        }
        if type == .jpeg {
            // JPEG has no see-through parts; they become white rather than black.
            options[kCGImageDestinationBackgroundColor] = CGColor(gray: 1, alpha: 1)
        }
        if type == .tiff {
            tiff[kCGImagePropertyTIFFCompression] = 5 // LZW, lossless
        }
        if let maxLongSide = settings.maxLongSide,
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int,
           max(width, height) > maxLongSide {
            options[kCGImageDestinationImageMaxPixelSize] = maxLongSide
        }
        if settings.removesLocation {
            options[kCGImagePropertyGPSDictionary] = null
            for key in [kCGImagePropertyIPTCCity, kCGImagePropertyIPTCSubLocation, kCGImagePropertyIPTCProvinceState,
                        kCGImagePropertyIPTCCountryPrimaryLocationName, kCGImagePropertyIPTCCountryPrimaryLocationCode,
                        kCGImagePropertyIPTCContentLocationName, kCGImagePropertyIPTCContentLocationCode,
                        kCGImagePropertyIPTCExtLocationCreated, kCGImagePropertyIPTCExtLocationShown] {
                iptc[key] = null
            }
        }
        if settings.removesCameraDetails {
            for key in [kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFSoftware, kCGImagePropertyTIFFHostComputer] {
                tiff[key] = null
            }
            for key in [kCGImagePropertyExifLensMake, kCGImagePropertyExifLensModel, kCGImagePropertyExifLensSerialNumber,
                        kCGImagePropertyExifLensSpecification, kCGImagePropertyExifBodySerialNumber, kCGImagePropertyExifCameraOwnerName] {
                exif[key] = null
            }
            for key in [kCGImagePropertyExifAuxDictionary, kCGImagePropertyMakerAppleDictionary, kCGImagePropertyMakerCanonDictionary,
                        kCGImagePropertyMakerNikonDictionary, kCGImagePropertyMakerMinoltaDictionary, kCGImagePropertyMakerFujiDictionary,
                        kCGImagePropertyMakerOlympusDictionary, kCGImagePropertyMakerPentaxDictionary, kCGImagePropertyCIFFDictionary] {
                options[key] = null
            }
        }
        if !tiff.isEmpty { options[kCGImagePropertyTIFFDictionary] = tiff }
        if !exif.isEmpty { options[kCGImagePropertyExifDictionary] = exif }
        if !iptc.isEmpty { options[kCGImagePropertyIPTCDictionary] = iptc }
        return options
    }
}
