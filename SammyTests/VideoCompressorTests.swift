import AVFoundation
import VideoToolbox
import XCTest
@testable import Sammy

@MainActor
final class VideoCompressorTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyVideo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testMath() {
        XCTAssertEqual(VideoMath.outputSize(for: CGSize(width: 1920, height: 1080), maxShortSide: 720), CGSize(width: 1280, height: 720))
        XCTAssertEqual(VideoMath.outputSize(for: CGSize(width: 1080, height: 1920), maxShortSide: 720), CGSize(width: 720, height: 1280), "Portrait keeps its shape")
        XCTAssertEqual(VideoMath.outputSize(for: CGSize(width: 640, height: 360), maxShortSide: 1080), CGSize(width: 640, height: 360), "Never larger")
        XCTAssertEqual(VideoMath.outputSize(for: CGSize(width: 640, height: 360), maxShortSide: 240), CGSize(width: 426, height: 240), "Even numbers")
        XCTAssertEqual(VideoMath.frameRate(source: 59.94, max: 30), 30)
        XCTAssertEqual(VideoMath.frameRate(source: 24, max: 30), 24)
        let hd = CGSize(width: 1920, height: 1080)
        let hevc = VideoMath.videoBitRate(size: hd, frameRate: 30, settings: VideoSettings(), sourceBitRate: 0)
        let h264 = VideoMath.videoBitRate(size: hd, frameRate: 30, settings: VideoSettings(codec: .h264), sourceBitRate: 0)
        XCTAssertEqual(hevc, 3_732_480, "1080p30 HEVC Balanced is about 3.7 Mbit/s")
        XCTAssertGreaterThan(h264, hevc)
        XCTAssertEqual(VideoMath.videoBitRate(size: hd, frameRate: 30, settings: VideoSettings(), sourceBitRate: 2_000_000), 1_700_000, "Never above 85% of the source")
        XCTAssertGreaterThan(VideoMath.videoBitRate(size: hd, frameRate: 60, settings: VideoSettings(), sourceBitRate: 0), hevc)
    }

    /// HEVC in MP4 at the same size and rate, with its sound, and much smaller.
    func testCompressesToHEVC() async throws {
        let source = try await makeClip(named: "clip.mov")
        let output = folder.appendingPathComponent("clip.mp4")
        let reports = Reports()
        try await VideoCompressor.compress(source, to: output, settings: VideoSettings()) { reports.add($0) }

        let video = try await info(of: output)
        XCTAssertEqual(video.codec, kCMVideoCodecType_HEVC)
        XCTAssertEqual(video.size, CGSize(width: 640, height: 360))
        XCTAssertEqual(video.frames, 120, accuracy: 2)
        XCTAssertTrue(video.hasAudio)
        XCTAssertEqual(video.duration, 2, accuracy: 0.1)
        XCTAssertLessThan(size(of: output), size(of: source) / 4)
        XCTAssertEqual(reports.last, 1)
        XCTAssertGreaterThan(reports.count, 5, "Progress along the way")
    }

    /// H.264 in MOV, scaled down, 30 frames a second, without sound; a turned video stays turned.
    func testScalesDropsFramesAndSound() async throws {
        // Turned upright, as a phone held upright records: a quarter turn and a shift.
        let upright = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 360, ty: 0)
        let source = try await makeClip(named: "clip.mov", transform: upright)
        let output = folder.appendingPathComponent("small.mov")
        let settings = VideoSettings(codec: .h264, quality: .smaller, maxShortSide: 240, maxFrameRate: 30, removesAudio: true, container: .mov)
        try await VideoCompressor.compress(source, to: output, settings: settings)

        let video = try await info(of: output)
        XCTAssertEqual(video.codec, kCMVideoCodecType_H264)
        XCTAssertEqual(video.size, CGSize(width: 426, height: 240))
        XCTAssertEqual(video.frames, 60, accuracy: 2)
        XCTAssertFalse(video.hasAudio)
        XCTAssertEqual(video.transform, upright)
        XCTAssertEqual(try output.resourceValues(forKeys: [.contentTypeKey]).contentType, .quickTimeMovie)
    }

    /// HDR stays HDR in HEVC, and becomes standard range in H.264.
    func testHDR() async throws {
        let source = try await makeClip(named: "hdr.mov", hdr: true)
        let sourceTracks = try await AVURLAsset(url: source).loadTracks(withMediaType: .video)
        let isHDR = try await sourceTracks[0].load(.mediaCharacteristics).contains(.containsHDRVideo)
        XCTAssertTrue(isHDR, "The test clip is HDR")

        let hevc = folder.appendingPathComponent("hdr.mp4")
        try await VideoCompressor.compress(source, to: hevc, settings: VideoSettings())
        let kept = try await info(of: hevc)
        XCTAssertEqual(kept.transferFunction, kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)

        let h264 = folder.appendingPathComponent("sdr.mp4")
        try await VideoCompressor.compress(source, to: h264, settings: VideoSettings(codec: .h264))
        let mapped = try await info(of: h264)
        XCTAssertEqual(mapped.transferFunction, kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String)
        XCTAssertEqual(mapped.size, CGSize(width: 640, height: 360))
    }

    /// An existing file is never touched; a failed or canceled run leaves nothing behind.
    func testFailuresLeaveNothing() async throws {
        let source = try await makeClip(named: "clip.mov")
        let existing = folder.appendingPathComponent("existing.mp4")
        try Data("keep me".utf8).write(to: existing)
        do {
            try await VideoCompressor.compress(source, to: existing, settings: VideoSettings())
            XCTFail("Should refuse")
        } catch {
            XCTAssertEqual(error as? VideoCompressor.Failure, .exists)
        }
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "keep me")

        let text = folder.appendingPathComponent("notes.mov")
        try Data("not a video".utf8).write(to: text)
        let fromText = folder.appendingPathComponent("notes.mp4")
        do {
            try await VideoCompressor.compress(text, to: fromText, settings: VideoSettings())
            XCTFail("Should fail")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: fromText.path))

        let canceled = folder.appendingPathComponent("canceled.mp4")
        let task = Task { try await VideoCompressor.compress(source, to: canceled, settings: VideoSettings()) }
        task.cancel()
        _ = await task.result
        XCTAssertFalse(FileManager.default.fileExists(atPath: canceled.path))
    }

    // MARK: - Making and reading clips

    private final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Double] = []
        func add(_ value: Double) { lock.withLock { values.append(value) } }
        var last: Double? { lock.withLock { values.last } }
        var count: Int { lock.withLock { values.count } }
    }

    private struct Info {
        var codec: FourCharCode?
        var size: CGSize
        var frames: Double
        var hasAudio: Bool
        var duration: Double
        var transform: CGAffineTransform
        var transferFunction: String?
    }

    private func info(of url: URL) async throws -> Info {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let (size, transform, formats) = try await track.load(.naturalSize, .preferredTransform, .formatDescriptions)
        let format = formats.first
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var frames = 0.0
        while let sample = output.copyNextSampleBuffer() {
            frames += Double(CMSampleBufferGetNumSamples(sample))
        }
        return Info(
            codec: format.map { CMFormatDescriptionGetMediaSubType($0) },
            size: size,
            frames: frames,
            hasAudio: !(try await asset.loadTracks(withMediaType: .audio)).isEmpty,
            duration: try await asset.load(.duration).seconds,
            transform: transform,
            transferFunction: format.flatMap { CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String }
        )
    }

    private func size(of url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    /// Two seconds of noise at 640x360, 60 frames a second, at a high bit rate, with a stereo tone.
    /// HDR clips are 10-bit HEVC in HLG.
    private func makeClip(named name: String, transform: CGAffineTransform = .identity, hdr: Bool = false) async throws -> URL {
        let video = folder.appendingPathComponent("video-" + name)
        let writer = try AVAssetWriter(outputURL: video, fileType: .mov)
        var settings: [String: Any] = [
            AVVideoCodecKey: hdr ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: 640,
            AVVideoHeightKey: 360,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 20_000_000],
        ]
        if hdr {
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ]
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: 20_000_000,
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
            ]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.transform = transform
        let format = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: format,
            kCVPixelBufferWidthKey as String: 640,
            kCVPixelBufferHeightKey as String: 360,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var random = SystemRandomNumberGenerator()
        for frame in 0..<120 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            let pool = try XCTUnwrap(adaptor.pixelBufferPool)
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            for plane in 0..<max(CVPixelBufferGetPlaneCount(pixels), 1) {
                let isPlanar = CVPixelBufferIsPlanar(pixels)
                guard let base = isPlanar ? CVPixelBufferGetBaseAddressOfPlane(pixels, plane) : CVPixelBufferGetBaseAddress(pixels) else { continue }
                let bytes = (isPlanar ? CVPixelBufferGetBytesPerRowOfPlane(pixels, plane) : CVPixelBufferGetBytesPerRow(pixels))
                    * (isPlanar ? CVPixelBufferGetHeightOfPlane(pixels, plane) : CVPixelBufferGetHeight(pixels))
                let words = base.bindMemory(to: UInt64.self, capacity: bytes / 8)
                for index in 0..<(bytes / 8) { words[index] = random.next() }
            }
            if hdr {
                CVBufferSetAttachment(pixels, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
                CVBufferSetAttachment(pixels, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
                CVBufferSetAttachment(pixels, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 60)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")

        // A two-second stereo tone, joined to the video.
        let tone = folder.appendingPathComponent("tone-\(UUID().uuidString).caf")
        let audioFormat = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: 96_000))
        pcm.frameLength = 96_000
        for channel in 0..<2 {
            for index in 0..<96_000 { pcm.floatChannelData![channel][index] = sin(Float(index) * 2 * .pi * 440 / 48_000) * 0.3 }
        }
        do {
            let file = try AVAudioFile(forWriting: tone, settings: audioFormat.settings)
            try file.write(from: pcm)
        }

        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: video)
        let audioAsset = AVURLAsset(url: tone)
        let range = CMTimeRange(start: .zero, duration: CMTime(value: 2, timescale: 1))
        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        let sourceVideo = try XCTUnwrap(videoTracks.first)
        let sourceAudio = try XCTUnwrap(audioTracks.first)
        let videoTrack = try XCTUnwrap(composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        try videoTrack.insertTimeRange(range, of: sourceVideo, at: .zero)
        videoTrack.preferredTransform = transform
        let audioTrack = try XCTUnwrap(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        try audioTrack.insertTimeRange(range, of: sourceAudio, at: .zero)

        let clip = folder.appendingPathComponent(name)
        let export = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        try await export.export(to: clip, as: .mov)
        return clip
    }
}
