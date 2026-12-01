import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Cuts the subject out of a photo, like Photos' Copy Subject: Vision finds the people, pets,
/// and things in front, on this Mac, and the copy keeps only them on a transparent background,
/// cropped to fit.
nonisolated enum SubjectCutter {
    enum Failure: Error { case unreadable, noSubject, unwritable }

    static func cutOut(_ source: URL, to destination: URL) throws {
        guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
              let original = CGImageSourceCreateImageAtIndex(input, 0, nil) else { throw Failure.unreadable }
        let properties = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any] ?? [:]
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        let handler = VNImageRequestHandler(cgImage: original, orientation: orientation)
        let request = VNGenerateForegroundInstanceMaskRequest()
        try VisionRetry.perform([request]) { try handler.perform([request]) }
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else { throw Failure.noSubject }
        let buffer = try observation.generateMaskedImage(ofInstances: observation.allInstances, from: handler, croppedToInstancesExtent: true)
        let masked = CIImage(cvPixelBuffer: buffer)
        // A transparent PNG is RGB. Wide-color photos keep their space; gray, CMYK, and indexed
        // pictures are drawn in sRGB, since RGBA can't be written in theirs.
        let colorSpace = original.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let result = CIContext().createCGImage(masked, from: masked.extent, format: .RGBA8, colorSpace: colorSpace),
              let output = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw Failure.unwritable }
        CGImageDestinationAddImage(output, result, nil)
        guard CGImageDestinationFinalize(output) else { throw Failure.unwritable }
    }
}
