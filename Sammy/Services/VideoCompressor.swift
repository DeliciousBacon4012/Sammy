import AVFoundation
import VideoToolbox

/// Makes a video smaller on the Mac's own encoders: decodes it, scales it, drops frames past the
/// chosen rate, and encodes HEVC or H.264 (on the media engine where the Mac has one) with AAC
/// sound, into MP4 or MOV. HDR stays HDR in HEVC and is tone-mapped to standard range in H.264.
nonisolated enum VideoCompressor {
    enum Failure: LocalizedError, Equatable {
        case exists
        case noVideo
        case unreadable
        case unwritable

        var errorDescription: String? {
            switch self {
            case .exists: String(localized: "A file with that name is already there.")
            case .noVideo: String(localized: "This file has no video in it.")
            case .unreadable: String(localized: "macOS can't read this video.")
            case .unwritable: String(localized: "Sammy couldn't write the smaller video.")
            }
        }
    }

    private typealias Provider = AVAssetReaderOutput.Provider<CMReadySampleBuffer<CMSampleBuffer.DynamicContent>>

    /// Compresses `source` into `destination`, which must not exist yet, reporting progress from
    /// 0 to 1. A run that fails or is canceled leaves nothing behind.
    @concurrent
    static func compress(_ source: URL, to destination: URL, settings: VideoSettings, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        // Checked first, so cleaning up after a failure never removes someone else's file.
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw Failure.exists }
        do {
            try await run(source, to: destination, settings: settings, progress: progress)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private static func run(_ source: URL, to destination: URL, settings: VideoSettings, progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = videoTracks.first else { throw Failure.noVideo }
        let (naturalSize, transform, sourceRate, sourceBitRate, characteristics) = try await track.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate, .mediaCharacteristics
        )
        let duration = try await asset.load(.duration)
        let audioTracks = settings.removesAudio ? [] : try await asset.loadTracks(withMediaType: .audio)
        let isHDR = characteristics.contains(.containsHDRVideo)
        let keepsHDR = isHDR && settings.codec == .hevc

        // Reading: decoded frames, 10-bit when HDR stays.
        let reader = try AVAssetReader(asset: asset)
        let decoded: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: keepsHDR ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ]
        let videoOutput: AVAssetReaderOutput
        var frameSize = naturalSize
        var writerTransform = transform
        if isHDR, !keepsHDR {
            // A composition in standard range tone-maps HDR frames, and turns them upright.
            var configuration = try await AVVideoComposition.Configuration(for: asset)
            configuration.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
            configuration.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
            configuration.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
            let output = AVAssetReaderVideoCompositionOutput(videoTracks: videoTracks, videoSettings: decoded)
            output.videoComposition = AVVideoComposition(configuration: configuration)
            videoOutput = output
            frameSize = configuration.renderSize
            writerTransform = .identity
        } else {
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: decoded)
            output.alwaysCopiesSampleData = false
            videoOutput = output
        }

        // Writing: the encoder scales to the new size; the picture keeps its rotation.
        let writer = try AVAssetWriter(outputURL: destination, fileType: settings.container == .mp4 ? .mp4 : .mov)
        writer.shouldOptimizeForNetworkUse = true
        let size = VideoMath.outputSize(for: frameSize, maxShortSide: settings.maxShortSide)
        let frameRate = VideoMath.frameRate(source: sourceRate, max: settings.maxFrameRate)
        let profile: String = switch settings.codec {
        case .h264: AVVideoProfileLevelH264HighAutoLevel
        case .hevc: (keepsHDR ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel) as String
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: settings.codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoScalingModeKey: AVVideoScalingModeResize,
            AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: true],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: VideoMath.videoBitRate(size: size, frameRate: frameRate, settings: settings, sourceBitRate: sourceBitRate),
                AVVideoExpectedSourceFrameRateKey: frameRate,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoAllowFrameReorderingKey: true,
                AVVideoProfileLevelKey: profile,
            ] as [String: Any],
        ])
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = writerTransform
        // The providers and receivers below add the outputs and inputs.
        guard reader.canAdd(videoOutput), writer.canAdd(videoInput) else { throw Failure.unwritable }

        // Sound: every audio track mixed into one, in AAC, mono or stereo as the source is.
        var audioOutput: AVAssetReaderAudioMixOutput?
        var audioInput: AVAssetWriterInput?
        if !audioTracks.isEmpty {
            let format = try await audioTracks[0].load(.formatDescriptions).first?.audioStreamBasicDescription
            let channels = format.map { Int($0.mChannelsPerFrame) == 1 ? 1 : 2 } ?? 2
            let sampleRate = format.map { [44_100, 48_000].contains(Int($0.mSampleRate)) ? Int($0.mSampleRate) : 48_000 } ?? 48_000
            let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVNumberOfChannelsKey: channels,
                AVSampleRateKey: sampleRate,
            ])
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: channels,
                AVSampleRateKey: sampleRate,
                AVEncoderBitRateKey: VideoMath.audioBitRate(settings.quality) * channels / 2,
            ])
            input.expectsMediaDataInRealTime = false
            if reader.canAdd(output), writer.canAdd(input) {
                audioOutput = output
                audioInput = input
            }
        }

        // Frames closer together than the chosen rate allows are dropped.
        let step: CMTime? = settings.maxFrameRate.flatMap { Float($0) < sourceRate - 0.5 ? CMTime(value: 1, timescale: CMTimeScale($0)) : nil }
        let videoProvider = reader.outputProvider(for: videoOutput)
        let videoReceiver = writer.inputReceiver(for: videoInput)
        var audioProvider: Provider?
        var audioReceiver: AVAssetWriterInput.SampleBufferReceiver?
        if let audioOutput, let audioInput {
            audioProvider = reader.outputProvider(for: audioOutput)
            audioReceiver = writer.inputReceiver(for: audioInput)
        }

        guard reader.startReading() else { throw reader.error ?? Failure.unreadable }
        guard writer.startWriting() else { throw writer.error ?? Failure.unwritable }
        writer.startSession(atSourceTime: .zero)
        do {
            // Video and sound go side by side, as the writer interleaves them.
            async let video: Void = copyVideo(from: videoProvider, to: videoReceiver, step: step, duration: duration, progress: progress)
            async let audio: Void = copyAudio(from: audioProvider, to: audioReceiver)
            _ = try await (video, audio)
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            throw error
        }
        if reader.status == .failed { throw reader.error ?? Failure.unreadable }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.unwritable }
        progress(1)
    }

    private static func copyAudio(from provider: Provider?, to receiver: AVAssetWriterInput.SampleBufferReceiver?) async throws {
        guard let provider, let receiver else { return }
        while let sample = try await provider.next() {
            try Task.checkCancellation()
            try await receiver.append(sample)
        }
        receiver.finish()
    }

    private static func copyVideo(from provider: Provider, to receiver: AVAssetWriterInput.SampleBufferReceiver, step: CMTime?, duration: CMTime, progress: @Sendable (Double) -> Void) async throws {
        var next = CMTime.invalid
        var reported = 0.0
        while let sample = try await provider.next() {
            try Task.checkCancellation()
            let time = sample.presentationTimeStamp
            if let step {
                if next.isValid, time < next { continue }
                // Back on the grid after each kept frame, or from this one after a gap.
                next = next.isValid && time < next + step ? next + step : time + step
            }
            try await receiver.append(sample)
            if duration.seconds > 0 {
                let done = min(time.seconds / duration.seconds, 1)
                // Often enough for a progress bar, not once a frame.
                if done - reported >= 0.005 {
                    reported = done
                    progress(done)
                }
            }
        }
        receiver.finish()
    }
}
