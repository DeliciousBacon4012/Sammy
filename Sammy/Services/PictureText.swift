import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Reads the lines of text in a picture and draws other text over them, for translating signs,
/// menus, and screenshots. Vision reads on this Mac; nothing is sent anywhere.
nonisolated enum PictureText {
    enum Failure: Error { case unreadable, unwritable }

    /// A line of text and where it is, in Vision's coordinates: 0 to 1, from the bottom left.
    struct Line: Equatable, Sendable {
        let text: String
        let box: CGRect
    }

    /// An upright copy of the picture, the type to save it as, and its lines of text.
    struct Reading: @unchecked Sendable {
        let image: CGImage
        let type: UTType
        let lines: [Line]
    }

    static func read(_ source: URL) throws -> Reading {
        guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
              let original = CGImageSourceCreateImageAtIndex(input, 0, nil) else { throw Failure.unreadable }
        let properties = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any] ?? [:]
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let uprightImage = CIImage(cgImage: original).oriented(orientation)
        guard let upright = CIContext().createCGImage(uprightImage, from: uprightImage.extent, format: .RGBA8, colorSpace: colorSpace) else { throw Failure.unreadable }
        let lines = try recognize(upright)
        let type = CGImageSourceGetType(input).flatMap { UTType($0 as String) } ?? .png
        return Reading(image: upright, type: savable(type), lines: lines)
    }

    /// Reads the lines of text with Vision. When the Neural Engine is busy with other work and
    /// refuses, it tries again a moment later, twice.
    static func recognize(_ image: CGImage) throws -> [Line] {
        var attempt = 0
        while true {
            do {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.automaticallyDetectsLanguage = true
                try VNImageRequestHandler(cgImage: image).perform([request])
                return (request.results ?? []).compactMap { observation -> Line? in
                    guard let text = observation.topCandidates(1).first?.string, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                    return Line(text: text, box: observation.boundingBox)
                }
            } catch {
                attempt += 1
                guard attempt < 3 else { throw error }
                Thread.sleep(forTimeInterval: 0.5 * Double(attempt))
            }
        }
    }

    /// The picture's own type when macOS can write it, or PNG.
    static func savable(_ type: UTType) -> UTType {
        let writable = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return [.jpeg, .png, .heic, .tiff].contains(type) && writable.contains(type.identifier) ? type : .png
    }

    /// Covers each line with the color around it and writes its new text there in black or
    /// white, whichever stands out, shrunk to fit the line's width.
    static func draw(_ texts: [String], over lines: [Line], in image: CGImage) throws -> CGImage {
        let width = image.width
        let height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure.unwritable }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let source = CIImage(cgImage: image)
        let ciContext = CIContext(options: [.workingColorSpace: NSNull()])
        for (line, text) in zip(lines, texts) {
            let box = CGRect(x: line.box.minX * Double(width), y: line.box.minY * Double(height), width: line.box.width * Double(width), height: line.box.height * Double(height))
            let padded = box.insetBy(dx: -box.height * 0.15, dy: -box.height * 0.15).intersection(CGRect(x: 0, y: 0, width: width, height: height))
            guard !padded.isEmpty else { continue }
            let (red, green, blue) = backgroundColor(around: padded, in: source, bounds: CGRect(x: 0, y: 0, width: width, height: height), context: ciContext)
            context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
            context.fill(padded)
            let luminance = 0.299 * red + 0.587 * green + 0.114 * blue
            let ink = luminance > 0.55 ? CGColor(gray: 0, alpha: 1) : CGColor(gray: 1, alpha: 1)
            draw(text, in: box, color: ink, context: context)
        }
        guard let result = context.makeImage() else { throw Failure.unwritable }
        return result
    }

    static func write(_ image: CGImage, as type: UTType, to url: URL) throws {
        guard let output = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw Failure.unwritable }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw Failure.unwritable }
    }

    /// The color of a ring just outside the line, so the cover matches what's around the text
    /// rather than mixing in the text's own ink. A line that fills the picture uses its own area.
    private static func backgroundColor(around rect: CGRect, in image: CIImage, bounds: CGRect, context: CIContext) -> (Double, Double, Double) {
        let outer = rect.insetBy(dx: -rect.height * 0.3, dy: -rect.height * 0.3).intersection(bounds)
        let inner = averageColor(of: image, in: rect, context: context)
        let ringArea = outer.width * outer.height - rect.width * rect.height
        guard ringArea > rect.width * rect.height * 0.1 else { return inner }
        let whole = averageColor(of: image, in: outer, context: context)
        func ring(_ outside: Double, _ inside: Double) -> Double {
            min(1, max(0, (outside * outer.width * outer.height - inside * rect.width * rect.height) / ringArea))
        }
        return (ring(whole.0, inner.0), ring(whole.1, inner.1), ring(whole.2, inner.2))
    }

    private static func averageColor(of image: CIImage, in rect: CGRect, context: CIContext) -> (Double, Double, Double) {
        let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: image, kCIInputExtentKey: CIVector(cgRect: rect)])
        var pixel = [UInt8](repeating: 0, count: 4)
        if let output = filter?.outputImage {
            context.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        }
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }

    private static func draw(_ text: String, in box: CGRect, color: CGColor, context: CGContext) {
        var size = box.height * 0.8
        var line: CTLine
        var bounds: CGRect
        repeat {
            let font = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let string = NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font, .init(kCTForegroundColorAttributeName as String): color])
            line = CTLineCreateWithAttributedString(string)
            bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
            size *= 0.92
        } while bounds.width > box.width && size > 4
        // Centered on the line, so a shorter translation sits where the original was read.
        context.textPosition = CGPoint(x: box.minX + max(0, (box.width - bounds.width) / 2) - bounds.minX, y: box.midY - bounds.midY)
        CTLineDraw(line, context)
    }
}
