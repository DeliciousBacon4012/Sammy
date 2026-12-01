import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

/// GIFs in and out, on Apple's own frameworks. A GIF becomes an HEVC or H.264 video (usually a
/// tenth of the size or less), a video becomes a GIF, or a GIF becomes a smaller GIF. Which one
/// comes from the source's and the destination's extensions.
nonisolated enum GIFConverter {
    enum Failure: LocalizedError, Equatable {
        case exists
        case unreadable
        case noVideo
        case unwritable

        var errorDescription: String? {
            switch self {
            case .exists: String(localized: "A file with that name is already there.")
            case .unreadable: String(localized: "macOS can't read this GIF.")
            case .noVideo: String(localized: "This file has no video in it.")
            case .unwritable: String(localized: "Sammy couldn't write the new file.")
            }
        }
    }

    /// Converts `source` into `destination`, which must not exist yet, reporting progress from
    /// 0 to 1. A run that fails or is canceled leaves nothing behind.
    @concurrent
    static func convert(_ source: URL, to destination: URL, video: VideoSettings, gif: GIFSettings, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        // Checked first, so cleaning up after a failure never removes someone else's file.
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw Failure.exists }
        let fromGIF = UTType(filenameExtension: source.pathExtension)?.conforms(to: .gif) == true
        let toGIF = UTType(filenameExtension: destination.pathExtension)?.conforms(to: .gif) == true
        do {
            switch (fromGIF, toGIF) {
            case (true, true): try shrinkGIF(source, to: destination, gif: gif, progress: progress)
            case (true, false): try await gifToVideo(source, to: destination, video: video, progress: progress)
            case (false, true): try await videoToGIF(source, to: destination, gif: gif, progress: progress)
            case (false, false): throw Failure.unwritable
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    // MARK: - GIF to GIF

    private static func shrinkGIF(_ source: URL, to destination: URL, gif: GIFSettings, progress: @Sendable (Double) -> Void) throws {
        let frames = try readGIF(source)
        let kept = GIFMath.keptFrames(delays: frames.delays, frameRate: gif.frameRate)
        let size = scaledSize(frames.size, maxSide: gif.maxSide)
        let delays = GIFMath.hundredths(kept.map(\.delay))
        let output = try gifDestination(destination, count: kept.count)
        for (number, frame) in kept.enumerated() {
            try Task.checkCancellation()
            guard let image = CGImageSourceCreateImageAtIndex(frames.source, frame.index, nil),
                  let scaled = draw(image, size: size, background: nil)
            else { throw Failure.unreadable }
            CGImageDestinationAddImage(output, scaled, frameProperties(delay: delays[number]))
            progress(Double(number + 1) / Double(kept.count))
        }
        guard CGImageDestinationFinalize(output) else { throw Failure.unwritable }
    }

    // MARK: - Video to GIF

    private static func videoToGIF(_ source: URL, to destination: URL, gif: GIFSettings, progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideo }
        let sourceRate = Double(try await track.load(.nominalFrameRate))
        let duration = try await asset.load(.duration).seconds
        let rate = sourceRate > 0 ? min(Double(gif.frameRate), sourceRate) : Double(gif.frameRate)
        let step = 1 / rate
        let count = max(1, Int((duration / step).rounded(.down)))
        let times = (0..<count).map { CMTime(seconds: Double($0) * step, preferredTimescale: 600) }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        if let maxSide = gif.maxSide { generator.maximumSize = CGSize(width: maxSide, height: maxSide) }
        // Any frame within half a step will do, which is much faster than exact ones.
        generator.requestedTimeToleranceBefore = CMTime(seconds: step / 2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: step / 2, preferredTimescale: 600)

        let output = try gifDestination(destination, count: count)
        let delays = GIFMath.hundredths(Array(repeating: step, count: count))
        var previous: CGImage?
        var written = 0
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            guard written < count else { break }
            // A frame that can't be read repeats the one before, so the timing holds.
            guard let image = (try? result.image) ?? previous else { throw Failure.unreadable }
            CGImageDestinationAddImage(output, image, frameProperties(delay: delays[written]))
            previous = image
            written += 1
            progress(Double(written) / Double(count))
        }
        guard written == count, CGImageDestinationFinalize(output) else { throw Failure.unwritable }
    }

    // MARK: - GIF to video

    private static func gifToVideo(_ source: URL, to destination: URL, video: VideoSettings, progress: @Sendable (Double) -> Void) async throws {
        let frames = try readGIF(source)
        let total = frames.delays.reduce(0, +)
        let kept = GIFMath.keptFrames(delays: frames.delays, frameRate: video.maxFrameRate)
        let size = VideoMath.outputSize(for: frames.size, maxShortSide: video.maxShortSide)
        let rate = Float(Double(kept.count) / max(total, 0.01))
        // Like any video Sammy makes, never more bits each second than the GIF itself had.
        let gifBytes = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let gifBitRate = Float(Double(gifBytes) * 8 / max(total, 0.01))
        let codec = video.codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264
        let profile = video.codec == .hevc ? kVTProfileLevel_HEVC_Main_AutoLevel as String : AVVideoProfileLevelH264HighAutoLevel

        let writer = try AVAssetWriter(outputURL: destination, fileType: video.container == .mp4 ? .mp4 : .mov)
        writer.shouldOptimizeForNetworkUse = true
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: true],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: VideoMath.videoBitRate(size: size, frameRate: rate, settings: video, sourceBitRate: gifBitRate),
                AVVideoExpectedSourceFrameRateKey: rate,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoProfileLevelKey: profile,
            ] as [String: Any],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        guard writer.canAdd(input) else { throw Failure.unwritable }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.unwritable }
        writer.startSession(atSourceTime: .zero)

        var time = 0.0
        do {
            for (number, frame) in kept.enumerated() {
                try Task.checkCancellation()
                guard let image = CGImageSourceCreateImageAtIndex(frames.source, frame.index, nil) else { throw Failure.unreadable }
                let buffer = try pixelBuffer(image, size: size, pool: adaptor.pixelBufferPool)
                while !input.isReadyForMoreMediaData {
                    try await Task.sleep(for: .milliseconds(2))
                }
                guard adaptor.append(buffer, withPresentationTime: CMTime(seconds: time, preferredTimescale: 600)) else {
                    throw writer.error ?? Failure.unwritable
                }
                time += frame.delay
                progress(Double(number + 1) / Double(kept.count))
            }
        } catch {
            writer.cancelWriting()
            throw error
        }
        input.markAsFinished()
        // The last frame shows for as long as it did in the GIF.
        writer.endSession(atSourceTime: CMTime(seconds: time, preferredTimescale: 600))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.unwritable }
    }

    // MARK: - Frames

    /// Every frame's delay and the picture's size. ImageIO hands back each frame whole, with
    /// the ones before it drawn underneath as the GIF asks.
    private static func readGIF(_ url: URL) throws -> (source: CGImageSource, delays: [Double], size: CGSize) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) as String? == UTType.gif.identifier,
              CGImageSourceGetCount(source) > 0,
              let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = first[kCGImagePropertyPixelWidth] as? Int,
              let height = first[kCGImagePropertyPixelHeight] as? Int
        else { throw Failure.unreadable }
        let delays = (0..<CGImageSourceGetCount(source)).map {
            GIFMath.delay(CGImageSourceCopyPropertiesAtIndex(source, $0, nil) as? [CFString: Any])
        }
        return (source, delays, CGSize(width: width, height: height))
    }

    /// A GIF that loops forever, as the original almost always did.
    private static func gifDestination(_ url: URL, count: Int) throws -> CGImageDestination {
        guard let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw Failure.unwritable
        }
        CGImageDestinationSetProperties(output, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        return output
    }

    private static func frameProperties(delay: Double) -> CFDictionary {
        [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary
    }

    /// The size with its longer side at most `maxSide`, never larger.
    static func scaledSize(_ size: CGSize, maxSide: Int?) -> CGSize {
        guard let maxSide, max(size.width, size.height) > CGFloat(maxSide) else { return size }
        let scale = CGFloat(maxSide) / max(size.width, size.height)
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    /// `image` drawn at `size`, on `background` or kept see-through.
    private static func draw(_ image: CGImage, size: CGSize, background: CGColor?) -> CGImage? {
        if size.width == CGFloat(image.width), size.height == CGFloat(image.height), background == nil { return image }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let rect = CGRect(origin: .zero, size: size)
        if let background {
            context.setFillColor(background)
            context.fill(rect)
        }
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// A video frame: `image` scaled to `size` on white, since video has no see-through parts.
    private static func pixelBuffer(_ image: CGImage, size: CGSize, pool: CVPixelBufferPool?) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        if let pool {
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        } else {
            CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, nil, &made)
        }
        guard let buffer = made else { throw Failure.unwritable }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { throw Failure.unwritable }
        let rect = CGRect(origin: .zero, size: size)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        return buffer
    }
}
