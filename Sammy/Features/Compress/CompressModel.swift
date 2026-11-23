import AVFoundation
import Foundation
import Observation
import UniformTypeIdentifiers

/// Compresses videos, a couple at a time, each saved beside its original as
/// "Name (Compressed).mp4". The original is never changed.
nonisolated protocol VideoCompressing: Sendable {
    func compress(_ source: URL, to destination: URL, settings: VideoSettings, progress: @escaping @Sendable (Double) -> Void) async throws
}

nonisolated struct LiveVideoCompressor: VideoCompressing {
    func compress(_ source: URL, to destination: URL, settings: VideoSettings, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await VideoCompressor.compress(source, to: destination, settings: settings, progress: progress)
    }
}

/// One video in the list.
struct CompressJob: Identifiable, Equatable {
    let id = UUID()
    let source: URL
    let before: Int64
    var details: VideoDetails?
    var state = State.ready

    enum State: Equatable {
        /// Added, waiting for Compress.
        case ready
        /// Its turn comes when one compressing now finishes.
        case waiting
        case compressing(Double)
        case done(output: URL, after: Int64)
        /// The result came out no smaller, so it was thrown away.
        case alreadySmall
        case failed(String)
        case canceled

        var isFinished: Bool {
            switch self {
            case .done, .alreadySmall, .failed, .canceled: true
            case .ready, .waiting, .compressing: false
            }
        }

        var isCompressing: Bool {
            if case .compressing = self { return true }
            return false
        }
    }
}

/// What the list shows about a video before it's compressed.
nonisolated struct VideoDetails: Equatable, Sendable {
    /// As it plays, turned upright.
    var size: CGSize
    var duration: Double
    var frameRate: Float
    var thumbnail: CGImage?

    @concurrent
    static func load(_ url: URL) async -> VideoDetails? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let loaded = try? await track.load(.naturalSize, .preferredTransform, .nominalFrameRate),
              let duration = try? await asset.load(.duration)
        else { return nil }
        let (size, transform, rate) = loaded
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 160, height: 160)
        let thumbnail = try? await generator.image(at: CMTime(seconds: min(1, duration.seconds / 2), preferredTimescale: 600)).image
        let upright = size.applying(transform)
        return VideoDetails(size: CGSize(width: abs(upright.width), height: abs(upright.height)), duration: duration.seconds, frameRate: rate, thumbnail: thumbnail)
    }
}

@Observable
final class CompressModel {
    private(set) var jobs: [CompressJob] = []
    /// The choices on the Options side, kept between launches.
    var settings: VideoSettings {
        didSet {
            if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Self.settingsKey) }
        }
    }

    /// How many compress at once. Apple silicon's media engines handle two well.
    @ObservationIgnored var parallel = 2
    @ObservationIgnored private let compressor: any VideoCompressing
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var tasks: [CompressJob.ID: Task<Void, Never>] = [:]
    /// Where running jobs write, so two never pick the same name.
    @ObservationIgnored private var reserved: Set<URL> = []

    private static let settingsKey = "compress.videoSettings"

    init(compressor: any VideoCompressing = LiveVideoCompressor(), defaults: UserDefaults = .standard) {
        self.compressor = compressor
        self.defaults = defaults
        settings = defaults.data(forKey: Self.settingsKey).flatMap { try? JSONDecoder().decode(VideoSettings.self, from: $0) } ?? VideoSettings()
    }

    var readyCount: Int { jobs.count { $0.state == .ready } }
    var isCompressing: Bool { jobs.contains { $0.state.isCompressing || $0.state == .waiting } }
    var hasFinished: Bool { jobs.contains { $0.state.isFinished } }

    /// What the finished ones saved, before and after, for the bar.
    var saved: (before: Int64, after: Int64) {
        jobs.reduce((0, 0)) { total, job in
            guard case .done(_, let after) = job.state else { return total }
            return (total.0 + job.before, total.1 + after)
        }
    }

    /// About how big the compressed copy will be with the current options, from the same
    /// math the encoder uses. Nil until the video's details are read.
    func estimate(for job: CompressJob) -> Int64? {
        guard let details = job.details, details.duration > 0 else { return nil }
        let size = VideoMath.outputSize(for: details.size, maxShortSide: settings.maxShortSide)
        let rate = VideoMath.frameRate(source: details.frameRate, max: settings.maxFrameRate)
        let sourceBitRate = Float(Double(job.before) * 8 / details.duration)
        let video = VideoMath.videoBitRate(size: size, frameRate: rate, settings: settings, sourceBitRate: sourceBitRate)
        let audio = settings.removesAudio ? 0 : VideoMath.audioBitRate(settings.quality)
        return min(Int64(Double(video + audio) * details.duration / 8), job.before)
    }

    /// Adds the videos among `urls` that aren't in the list yet. Returns how many were added.
    @discardableResult
    func add(_ urls: [URL]) -> Int {
        var added = 0
        for url in urls.map(\.standardizedFileURL) where Self.isVideo(url) {
            guard !jobs.contains(where: { $0.source == url && !$0.state.isFinished }) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            let job = CompressJob(source: url, before: size)
            jobs.append(job)
            added += 1
            Task {
                let details = await VideoDetails.load(url)
                update(job.id) { $0.details = details }
            }
        }
        return added
    }

    static func isVideo(_ url: URL) -> Bool {
        guard url.isFileURL, !url.hasDirectoryPath, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .movie)
    }

    /// Starts every video that's ready, a couple at a time.
    func compressAll() {
        for index in jobs.indices where jobs[index].state == .ready {
            jobs[index].state = .waiting
        }
        startNext()
    }

    /// Tries a failed or canceled video again.
    func retry(_ id: CompressJob.ID) {
        update(id) { $0.state = .waiting }
        startNext()
    }

    /// Stops a video that's compressing or waiting; what it wrote is removed.
    func cancel(_ id: CompressJob.ID) {
        if let task = tasks[id] {
            task.cancel()
        } else {
            update(id) { if $0.state == .waiting { $0.state = .canceled } }
        }
    }

    func cancelAll() {
        for job in jobs where job.state == .waiting || job.state.isCompressing { cancel(job.id) }
    }

    /// Takes a video off the list, stopping it first. Files already written stay.
    func remove(_ id: CompressJob.ID) {
        tasks[id]?.cancel()
        jobs.removeAll { $0.id == id }
    }

    func clearFinished() {
        jobs.removeAll { $0.state.isFinished }
    }

    private func startNext() {
        while jobs.count(where: { $0.state.isCompressing }) < parallel, let job = jobs.first(where: { $0.state == .waiting }) {
            start(job)
        }
    }

    private func start(_ job: CompressJob) {
        let destination = destination(for: job.source)
        reserved.insert(destination)
        update(job.id) { $0.state = .compressing(0) }
        let settings = settings
        let compressor = compressor
        tasks[job.id] = Task {
            let state: CompressJob.State
            do {
                try await compressor.compress(job.source, to: destination, settings: settings) { value in
                    Task { @MainActor in self.progress(job.id, value) }
                }
                let after = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                if after >= job.before, job.before > 0 {
                    try? FileManager.default.removeItem(at: destination)
                    state = .alreadySmall
                } else {
                    state = .done(output: destination, after: after)
                }
            } catch {
                // AVFoundation reports a stop in its own words, so a canceled task decides.
                state = Task.isCancelled || error is CancellationError ? .canceled : .failed(error.localizedDescription)
            }
            reserved.remove(destination)
            tasks[job.id] = nil
            update(job.id) { $0.state = state }
            startNext()
        }
    }

    private func progress(_ id: CompressJob.ID, _ value: Double) {
        update(id) { if $0.state.isCompressing { $0.state = .compressing(value) } }
    }

    private func update(_ id: CompressJob.ID, _ change: (inout CompressJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[index])
    }

    /// "Name (Compressed).mp4" beside the original, or "Name (Compressed 2).mp4" and so on.
    private func destination(for source: URL) -> URL {
        let folder = source.deletingLastPathComponent()
        let name = source.deletingPathExtension().lastPathComponent
        let ext = settings.container.pathExtension
        var number = 1
        while true {
            let suffix = number == 1 ? String(localized: "Compressed") : String(localized: "Compressed \(number)")
            let url = folder.appendingPathComponent("\(name) (\(suffix)).\(ext)")
            if !reserved.contains(url), !FileManager.default.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }
}
