import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import Vision

/// A part of a picture that gives someone away.
nonisolated struct PrivateRegion: Hashable, Sendable {
    enum Kind: String, Sendable { case face, email, phone, address }
    let kind: Kind
    /// In Vision's normalized coordinates: 0 to 1, from the bottom left.
    let box: CGRect
}

/// Covers faces, email addresses, phone numbers, and street addresses in pictures. Vision finds
/// faces and reads the text on the Mac itself; macOS's data detector picks the private parts out
/// of the text. Faces are pixelated in big blocks; text is filled with the color of its own area,
/// so nothing of it is left to sharpen.
nonisolated enum DetailBlurrer {
    enum Failure: Error { case unreadable, unwritable }

    /// Writes an upright copy with every private region covered and none of the original's
    /// details (location, camera, author). Returns what was covered.
    @discardableResult
    static func blurImage(at source: URL, to destination: URL) throws -> [PrivateRegion] {
        guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
              let type = CGImageSourceGetType(input),
              let original = CGImageSourceCreateImageAtIndex(input, 0, nil) else { throw Failure.unreadable }
        let properties = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any] ?? [:]
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        let context = CIContext()
        let colorSpace = original.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        // Turned upright first, so Vision reads text the way it's seen.
        let uprightImage = CIImage(cgImage: original).oriented(orientation)
        guard let upright = context.createCGImage(uprightImage, from: uprightImage.extent, format: .RGBA8, colorSpace: colorSpace) else { throw Failure.unreadable }
        let found = try regions(in: upright)
        let covered = cover(found, in: CIImage(cgImage: upright))
        guard let result = context.createCGImage(covered, from: covered.extent, format: .RGBA8, colorSpace: colorSpace),
              let output = CGImageDestinationCreateWithURL(destination as CFURL, type, 1, nil) else { throw Failure.unwritable }
        CGImageDestinationAddImage(output, result, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw Failure.unwritable }
        return found
    }

    /// Faces and private text in an upright picture.
    static func regions(in image: CGImage) throws -> [PrivateRegion] {
        let faces = VNDetectFaceRectanglesRequest()
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([faces, text])
        var found = (faces.results ?? []).map { PrivateRegion(kind: .face, box: $0.boundingBox) }
        for line in text.results ?? [] {
            guard let candidate = line.topCandidates(1).first else { continue }
            for match in matches(in: candidate.string) {
                if let box = try? candidate.boundingBox(for: match.range)?.boundingBox {
                    found.append(PrivateRegion(kind: match.kind, box: box))
                }
            }
        }
        return found
    }

    /// Email addresses, phone numbers, and street addresses in a line of text. Other links stay.
    static func matches(in string: String) -> [(kind: PrivateRegion.Kind, range: Range<String.Index>)] {
        let types: NSTextCheckingResult.CheckingType = [.link, .phoneNumber, .address]
        guard let detector = try? NSDataDetector(types: types.rawValue) else { return [] }
        return detector.matches(in: string, range: NSRange(string.startIndex..., in: string)).compactMap { result in
            guard let range = Range(result.range, in: string) else { return nil }
            switch result.resultType {
            case .phoneNumber: return (.phone, range)
            case .address: return (.address, range)
            case .link where result.url?.scheme == "mailto": return (.email, range)
            default: return nil
            }
        }
    }

    /// Faces pixelated in blocks a sixth of their size; text filled with its area's average color.
    /// Each region grows a little so nothing peeks out at the edges.
    static func cover(_ regions: [PrivateRegion], in image: CIImage) -> CIImage {
        let extent = image.extent
        var output = image
        for region in regions {
            let box = VNImageRectForNormalizedRect(region.box, Int(extent.width), Int(extent.height)).offsetBy(dx: extent.minX, dy: extent.minY)
            let margin = max(2, min(box.width, box.height) * 0.15)
            let rect = box.insetBy(dx: -margin, dy: -margin).intersection(extent).integral
            guard !rect.isEmpty else { continue }
            let patch: CIImage?
            if region.kind == .face {
                let pixellate = CIFilter.pixellate()
                pixellate.inputImage = image.clampedToExtent()
                pixellate.scale = Float(max(8, max(rect.width, rect.height) / 6))
                pixellate.center = rect.origin
                patch = pixellate.outputImage?.cropped(to: rect)
            } else {
                let average = CIFilter.areaAverage()
                average.inputImage = image
                average.extent = rect
                patch = average.outputImage?.clampedToExtent().cropped(to: rect)
            }
            if let patch { output = patch.composited(over: output) }
        }
        return output
    }
}
