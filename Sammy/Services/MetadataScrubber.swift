import AVFoundation
import Foundation
import ImageIO
import PDFKit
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
        /// A PDF with a password, which saving again would leave unprotected.
        case locked
    }

    /// A video without its location, device, software, and author. The tracks are copied as
    /// they are (passthrough), so nothing is re-encoded; the title and the date it was made stay.
    @concurrent
    static func scrubVideo(_ source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let items = try? await asset.load(.metadata) else { throw Failure.unreadable }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { throw Failure.unwritable }
        session.metadata = items.filter(isKept)
        session.metadataItemFilter = .forSharing()
        let type: AVFileType = switch source.pathExtension.lowercased() {
        case "mp4": .mp4
        case "m4v": .m4v
        default: .mov
        }
        do {
            try await session.export(to: destination, as: type)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw Failure.unwritable
        }
    }

    /// A PDF without its author, the app that made it, the software that saved it, and its
    /// keywords. Pages, text, links, bookmarks, and the title stay. A PDF with a password is refused.
    @concurrent
    static func scrubPDF(_ source: URL, to destination: URL) async throws {
        guard let document = PDFDocument(url: source) else { throw Failure.unreadable }
        guard !document.isEncrypted else { throw Failure.locked }
        var attributes = document.documentAttributes ?? [:]
        for key in [PDFDocumentAttribute.authorAttribute, .creatorAttribute, .producerAttribute, .keywordsAttribute] {
            attributes[key] = nil
        }
        // Pages go into a fresh document, since saving the same one keeps old values the
        // PDF no longer points to (Quartz writes keywords as a separate object).
        let clean = PDFDocument()
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index)?.copy() as? PDFPage else { throw Failure.unreadable }
            clean.insert(page, at: index)
        }
        clean.documentAttributes = attributes
        clean.outlineRoot = document.outlineRoot
        guard clean.write(to: destination) else { throw Failure.unwritable }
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

    /// The only details a video keeps: its title, the date it was made, and how it plays. Cameras,
    /// phones, and editors write the rest under many names ("udta/%A9xyz", "uiso/loci"), so
    /// it's what stays that's listed, not what goes.
    static func isKept(_ item: AVMetadataItem) -> Bool {
        if let key = item.commonKey { return key == .commonKeyTitle || key == .commonKeyCreationDate }
        return item.identifier?.rawValue.lowercased().hasSuffix("com.apple.quicktime.full-frame-rate-playback-intent") == true
    }

    /// Metadata names that give away place, device, or person: ImageIO's XMP-style paths
    /// ("exif:GPSLatitude") and AVFoundation's identifiers ("mdta/com.apple.quicktime.make").
    static func isPrivate(_ path: String) -> Bool {
        let lowered = path.lowercased()
        if lowered.contains("com.apple.quicktime.") || lowered.hasPrefix("udta/") || lowered.hasPrefix("common/") {
            return ["location", "make", "model", "software", "author", "camera", "lens", "creator"].contains { lowered.contains($0) }
        }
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
