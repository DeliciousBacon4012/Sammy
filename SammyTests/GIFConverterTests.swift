import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Sammy

@MainActor
final class GIFConverterTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyGIF-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testTiming() {
        XCTAssertEqual(GIFMath.keptFrames(delays: Array(repeating: 0.05, count: 20), frameRate: nil).count, 20)
        let tenth = GIFMath.keptFrames(delays: Array(repeating: 0.05, count: 20), frameRate: 10)
        XCTAssertEqual(tenth.map(\.index), [0, 2, 4, 6, 8, 10, 12, 14, 16, 18])
        XCTAssertEqual(tenth.map(\.delay).reduce(0, +), 1, accuracy: 0.0001, "Runs as long as before")
        // A long first frame, then quick ones: the grid starts again after the long one.
        let uneven = GIFMath.keptFrames(delays: [0.5, 0.05, 0.05, 0.05, 0.05], frameRate: 10)
        XCTAssertEqual(uneven.map(\.index), [0, 1, 3])
        XCTAssertEqual(uneven.map(\.delay)[0], 0.5, accuracy: 0.0001)
        XCTAssertEqual(uneven.map(\.delay).reduce(0, +), 0.7, accuracy: 0.0001)
        // GIFs count in hundredths: 15 a second alternates, and a second still runs a second.
        let fifteen = GIFMath.hundredths(Array(repeating: 1.0 / 15, count: 15))
        XCTAssertEqual(Array(fifteen.prefix(3)), [0.07, 0.06, 0.07])
        XCTAssertEqual(fifteen.reduce(0, +), 1, accuracy: 0.0001)
        XCTAssertEqual(GIFMath.delay([kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.0]]), 0.1, "0 means a tenth, as in browsers")
        XCTAssertEqual(GIFMath.delay([kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: 0.05]]), 0.05)
        XCTAssertEqual(GIFConverter.scaledSize(CGSize(width: 200, height: 150), maxSide: 100), CGSize(width: 100, height: 75))
        XCTAssertEqual(GIFConverter.scaledSize(CGSize(width: 200, height: 150), maxSide: 480), CGSize(width: 200, height: 150), "Never larger")
    }

    /// A GIF becomes an HEVC video with every frame, at the same size and length, much smaller.
    func testGIFToVideo() async throws {
        let source = try makeGIF(named: "dance.gif")
        let output = folder.appendingPathComponent("dance.mp4")
        let reports = Reports()
        try await GIFConverter.convert(source, to: output, video: VideoSettings(), gif: GIFSettings()) { reports.add($0) }

        let asset = AVURLAsset(url: output)
        let track = try await XCTUnwrapAsync(await asset.loadTracks(withMediaType: .video).first)
        let (naturalSize, formats) = try await track.load(.naturalSize, .formatDescriptions)
        XCTAssertEqual(naturalSize, CGSize(width: 200, height: 150))
        XCTAssertEqual(formats.first?.mediaSubType, .hevc)
        let duration = try await asset.load(.duration).seconds
        let frames = try await frameCount(of: asset)
        XCTAssertEqual(duration, 1, accuracy: 0.02)
        XCTAssertEqual(frames, 20)
        XCTAssertLessThan(try size(of: output), try size(of: source))
        XCTAssertEqual(reports.values.last, 1)

        // H.264 at 10 frames a second keeps every other frame.
        let slower = folder.appendingPathComponent("dance.mov")
        try await GIFConverter.convert(source, to: slower, video: VideoSettings(codec: .h264, maxFrameRate: 10, container: .mov), gif: GIFSettings())
        let slowerAsset = AVURLAsset(url: slower)
        let slowerFrames = try await frameCount(of: slowerAsset)
        let slowerDuration = try await slowerAsset.load(.duration).seconds
        XCTAssertEqual(slowerFrames, 10)
        XCTAssertEqual(slowerDuration, 1, accuracy: 0.02)
    }

    /// A video becomes a looping GIF at the chosen size and rate.
    func testVideoToGIF() async throws {
        let video = folder.appendingPathComponent("clip.mov")
        try await GIFConverter.convert(try makeGIF(named: "clip.gif"), to: video, video: VideoSettings(container: .mov), gif: GIFSettings())
        let output = folder.appendingPathComponent("clip small.gif")
        try await GIFConverter.convert(video, to: output, video: VideoSettings(), gif: GIFSettings(makesGIFs: true, maxSide: 100, frameRate: 10))

        let gif = try readGIF(output)
        XCTAssertTrue((9...10).contains(gif.frames), "\(gif.frames) frames")
        XCTAssertEqual(gif.size, CGSize(width: 100, height: 75))
        XCTAssertEqual(gif.loopCount, 0, "Loops forever")
        XCTAssertEqual(gif.delays.first ?? 0, 0.1, accuracy: 0.001)
    }

    /// A GIF becomes a smaller GIF: fewer frames, smaller, the same length.
    func testShrinksGIF() async throws {
        let source = try makeGIF(named: "dance.gif")
        let output = folder.appendingPathComponent("dance small.gif")
        try await GIFConverter.convert(source, to: output, video: VideoSettings(), gif: GIFSettings(makesGIFs: true, maxSide: 100, frameRate: 10))
        let gif = try readGIF(output)
        XCTAssertEqual(gif.frames, 10)
        XCTAssertEqual(gif.size, CGSize(width: 100, height: 75))
        XCTAssertEqual(gif.delays.reduce(0, +), 1, accuracy: 0.02)
        XCTAssertLessThan(try size(of: output), try size(of: source))
    }

    func testFailures() async throws {
        let source = try makeGIF(named: "dance.gif")
        let taken = folder.appendingPathComponent("taken.mp4")
        try Data("keep me".utf8).write(to: taken)
        await assertThrows(.exists) { try await GIFConverter.convert(source, to: taken, video: VideoSettings(), gif: GIFSettings()) }
        XCTAssertEqual(try String(contentsOf: taken, encoding: .utf8), "keep me")

        let notAGIF = folder.appendingPathComponent("notes.gif")
        try Data("just text".utf8).write(to: notAGIF)
        let output = folder.appendingPathComponent("notes.mp4")
        await assertThrows(.unreadable) { try await GIFConverter.convert(notAGIF, to: output, video: VideoSettings(), gif: GIFSettings()) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "Nothing left behind")
    }

    // MARK: - Helpers

    /// 20 frames of 200 x 150, a twentieth of a second each: a square crossing a gradient.
    private func makeGIF(named name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 20, nil))
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let gradient = try XCTUnwrap(CGGradient(colorSpace: space, colorComponents: [0.9, 0.3, 0.2, 1, 0.2, 0.4, 0.9, 1], locations: [0, 1], count: 2))
        for frame in 0..<20 {
            let context = try XCTUnwrap(CGContext(data: nil, width: 200, height: 150, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 200, y: 150), options: [])
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: frame * 8, y: 50, width: 40, height: 40))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.05]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func readGIF(_ url: URL) throws -> (frames: Int, size: CGSize, loopCount: Int?, delays: [Double]) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let first = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let container = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let loop = (container?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] as? Int
        let delays = (0..<CGImageSourceGetCount(source)).map { GIFMath.delay(CGImageSourceCopyPropertiesAtIndex(source, $0, nil) as? [CFString: Any]) }
        return (CGImageSourceGetCount(source), CGSize(width: first[kCGImagePropertyPixelWidth] as? Int ?? 0, height: first[kCGImagePropertyPixelHeight] as? Int ?? 0), loop, delays)
    }

    private func frameCount(of asset: AVURLAsset) async throws -> Int {
        let track = try await XCTUnwrapAsync(await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            if sample.numSamples > 0 { count += 1 }
        }
        return count
    }

    private func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
        try XCTUnwrap(value, file: file, line: line)
    }

    private func size(of url: URL) throws -> Int {
        try XCTUnwrap(url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
    }

    private func assertThrows(_ expected: GIFConverter.Failure, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("Didn't throw", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? GIFConverter.Failure, expected, file: file, line: line)
        }
    }
}

/// Progress reports, gathered from any thread.
private final class Reports: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [Double] = []
    var values: [Double] { lock.withLock { _values } }
    func add(_ value: Double) { lock.withLock { _values.append(value) } }
}
