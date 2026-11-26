import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The details in a picture that say where it was taken, on what, and by whom, as ImageIO's
/// keys. Setting a key to null in ImageIO's options leaves it out of the copy.
nonisolated enum PrivateDetails {
    static func remove(
        location: Bool, camera: Bool, author: Bool,
        options: inout [CFString: Any], tiff: inout [CFString: Any], exif: inout [CFString: Any], iptc: inout [CFString: Any]
    ) {
        let null = kCFNull as Any
        if location {
            options[kCGImagePropertyGPSDictionary] = null
            for key in [kCGImagePropertyIPTCCity, kCGImagePropertyIPTCSubLocation, kCGImagePropertyIPTCProvinceState,
                        kCGImagePropertyIPTCCountryPrimaryLocationName, kCGImagePropertyIPTCCountryPrimaryLocationCode,
                        kCGImagePropertyIPTCContentLocationName, kCGImagePropertyIPTCContentLocationCode,
                        kCGImagePropertyIPTCExtLocationCreated, kCGImagePropertyIPTCExtLocationShown] {
                iptc[key] = null
            }
        }
        if camera {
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
        if author {
            tiff[kCGImagePropertyTIFFArtist] = null
            tiff[kCGImagePropertyTIFFCopyright] = null
            exif[kCGImagePropertyExifCameraOwnerName] = null
            for key in [kCGImagePropertyIPTCByline, kCGImagePropertyIPTCBylineTitle, kCGImagePropertyIPTCCredit,
                        kCGImagePropertyIPTCCopyrightNotice, kCGImagePropertyIPTCCreatorContactInfo, kCGImagePropertyIPTCWriterEditor] {
                iptc[key] = null
            }
        }
    }
}

/// Writes copies of files without the details that say where, on what, and by whom they were
/// made. What the file shows stays as it was.
nonisolated enum MetadataScrubber {
    enum Failure: Error {
        case unreadable
        case unwritable
    }

    /// A picture without its location, camera and lens, serial numbers, maker notes, and author,
    /// keeping its orientation, color, and the date taken. JPEG and HEIC are copied without being
    /// re-encoded, with all XMP left out; other formats are written again with the cleaned
    /// details, which loses nothing for lossless ones like PNG and TIFF.
    @concurrent
    static func scrubImage(_ source: URL, to destination: URL) async throws {
        guard let image = CGImageSourceCreateWithURL(source as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(image) > 0,
              let typeID = CGImageSourceGetType(image)
        else { throw Failure.unreadable }
        let type = UTType(typeID as String)
        let count = CGImageSourceGetCount(image)
        guard let output = CGImageDestinationCreateWithURL(destination as CFURL, typeID, count, nil) else { throw Failure.unwritable }

        if type == .jpeg || type == .heic {
            var options: [CFString: Any] = [
                kCGImageDestinationMergeMetadata: false,
                kCGImageMetadataShouldExcludeGPS: true,
                kCGImageMetadataShouldExcludeXMP: true,
            ]
            if let metadata = CGImageSourceCopyMetadataAtIndex(image, 0, nil) { options[kCGImageDestinationMetadata] = scrubbed(metadata) }
            guard CGImageDestinationCopyImageSource(output, image, options as CFDictionary, nil) else { throw Failure.unwritable }
            return
        }

        // Other formats are written again frame by frame with the cleaned details, keeping
        // orientation and each frame's timing, so an animated GIF or PNG stays animated.
        for index in 0..<count {
            guard let frame = CGImageSourceCreateImageAtIndex(image, index, nil) else { throw Failure.unreadable }
            let properties = (CGImageSourceCopyPropertiesAtIndex(image, index, nil) as? [CFString: Any]) ?? [:]
            var options: [CFString: Any] = [:]
            for key in [kCGImagePropertyOrientation, kCGImagePropertyGIFDictionary, kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
                options[key] = properties[key]
            }
            // PNG's own text fields can name the author, the software, and the device.
            if var png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any] {
                for key in [kCGImagePropertyPNGAuthor, kCGImagePropertyPNGCopyright, kCGImagePropertyPNGSoftware, kCGImagePropertyPNGDescription,
                            kCGImagePropertyPNGTitle, kCGImagePropertyPNGComment, kCGImagePropertyPNGDisclaimer, kCGImagePropertyPNGWarning,
                            kCGImagePropertyPNGSource] {
                    png[key] = nil
                }
                options[kCGImagePropertyPNGDictionary] = png
            }
            if type == .tiff { options[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5] } // LZW, lossless
            let metadata = CGImageSourceCopyMetadataAtIndex(image, index, nil).map(scrubbed)
            CGImageDestinationAddImageAndMetadata(output, frame, metadata, options as CFDictionary)
        }
        guard CGImageDestinationFinalize(output) else { throw Failure.unwritable }
    }

    /// A copy of the details without the private ones.
    private static func scrubbed(_ metadata: CGImageMetadata) -> CGMutableImageMetadata {
        let kept = CGImageMetadataCreateMutableCopy(metadata) ?? CGImageMetadataCreateMutable()
        var paths: [String] = []
        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { path, _ in
            paths.append(path as String)
            return true
        }
        for path in paths where isPrivate(path) {
            CGImageMetadataRemoveTagWithPath(kept, nil, path as CFString)
        }
        return kept
    }

    /// Metadata paths that give away place, device, or person, in ImageIO's XMP-style names.
    static func isPrivate(_ path: String) -> Bool {
        let name = path.split(separator: ":").last.map(String.init) ?? path
        let prefix = path.split(separator: ":").first.map(String.init) ?? ""
        if prefix == "aux" || name.hasPrefix("GPS") { return true }
        return [
            "Make", "Model", "Software", "HostComputer", "Artist", "Copyright",
            "BodySerialNumber", "LensSerialNumber", "LensMake", "LensModel", "LensSpecification", "CameraOwnerName",
            "City", "State", "Country", "Location", "CountryCode", "LocationCreated", "LocationShown", "SubLocation",
            "creator", "rights", "Credit", "AuthorsPosition", "CreatorContactInfo", "CreatorTool", "MakerNote",
        ].contains(name)
    }
}
