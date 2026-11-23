import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// Compresses videos, pictures, PDFs, and GIFs, a couple at a time, each saved beside its original as
/// "Name (Compressed).mp4". The original is never changed.
nonisolated protocol MediaCompressing: Sendable {
    func compress(_ source: URL, to destination: URL, settings: VideoSettings, progress: @escaping @Sendable (Double) -> Void) async throws
    func compress(_ source: URL, to destination: URL, settings: ImageSettings) async throws
    func compress(_ source: URL, to destination: URL, settings: PDFSettings) async throws
    /// A GIF into a video, a video into a GIF, or a GIF into a smaller GIF, by the extensions.
    func convert(_ source: URL, to destination: URL, video: VideoSettings, gif: GIFSettings, progress: @escaping @Sendable (Double) -> Void) async throws
}

nonisolated struct LiveMediaCompressor: MediaCompressing {
    func compress(_ source: URL, to destination: URL, settings: VideoSettings, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await VideoCompressor.compress(source, to: destination, settings: settings, progress: progress)
    }

    func compress(_ source: URL, to destination: URL, settings: ImageSettings) async throws {
        try await ImageCompressor.compress(source, to: destination, settings: settings)
    }

    func compress(_ source: URL, to destination: URL, settings: PDFSettings) async throws {
        try await PDFCompressor.compress(source, to: destination, settings: settings)
    }

    func convert(_ source: URL, to destination: URL, video: VideoSettings, gif: GIFSettings, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await GIFConverter.convert(source, to: destination, video: video, gif: gif, progress: progress)
    }
}

/// One video, picture, PDF, or GIF in the list.
struct CompressJob: Identifiable, Equatable {
    let id = UUID()
    let source: URL
    let kind: Kind
    let before: Int64
    var details: MediaDetails?
    var state = State.ready

    enum Kind: Equatable {
        case video
        case image
        case pdf
        case gif
    }

    enum State: Equatable {
        /// Added, waiting for Compress.
        case ready
        /// Its turn comes when one compressing now finishes.
        case waiting
        case compressing(Double)
        case done(output: URL, after: Int64)
        /// The result came out no smaller, so it was thrown away.
        case alreadySmall
        /// Why, and whether trying again could help.
        case failed(String, canRetry: Bool)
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

/// What the list shows about a file before it's compressed.
nonisolated struct MediaDetails: Equatable, Sendable {
    /// As it shows, turned upright; a PDF's first page in points.
    var size: CGSize
    /// Seconds; nil for a picture or a PDF.
    var duration: Double?
    var frameRate: Float?
    /// A PDF's pages.
    var pages: Int?
    var thumbnail: CGImage?

    @concurrent
    static func loadVideo(_ url: URL) async -> MediaDetails? {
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
        return MediaDetails(size: CGSize(width: abs(upright.width), height: abs(upright.height)), duration: duration.seconds, frameRate: rate, thumbnail: thumbnail)
    }

    @concurrent
    static func loadImage(_ url: URL) async -> MediaDetails? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        // Orientations 5 to 8 are turned a quarter, so they show the other way around.
        let isTurned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 160,
        ] as CFDictionary)
        return MediaDetails(size: isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height), thumbnail: thumbnail)
    }

    @concurrent
    static func loadGIF(_ url: URL) async -> MediaDetails? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let count = CGImageSourceGetCount(source)
        let duration = (0..<count).reduce(0) { $0 + GIFMath.delay(CGImageSourceCopyPropertiesAtIndex(source, $1, nil) as? [CFString: Any]) }
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 160,
        ] as CFDictionary)
        return MediaDetails(size: CGSize(width: width, height: height), duration: duration, frameRate: Float(Double(count) / max(duration, 0.01)), thumbnail: thumbnail)
    }

    @concurrent
    static func loadPDF(_ url: URL) async -> MediaDetails? {
        guard let document = CGPDFDocument(url as CFURL), document.numberOfPages > 0 else { return nil }
        guard document.isUnlocked, let page = document.page(at: 1) else {
            return MediaDetails(size: .zero, pages: document.numberOfPages)
        }
        let box = page.getBoxRect(.cropBox)
        let size = page.rotationAngle % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        // The first page, on white, 160 pixels on its longer side.
        let scale = 160 / max(size.width, size.height, 1)
        let width = max(Int(size.width * scale), 1), height = max(Int(size.height * scale), 1)
        var thumbnail: CGImage?
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(rect)
            context.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
            thumbnail = context.makeImage()
        }
        return MediaDetails(size: size, pages: document.numberOfPages, thumbnail: thumbnail)
    }
}

@Observable
final class CompressModel {
    private(set) var jobs: [CompressJob] = []
    /// The choices on the Options side, kept between launches.
    var videoSettings: VideoSettings {
        didSet { save(videoSettings, as: Self.videoKey) }
    }
    var imageSettings: ImageSettings {
        didSet { save(imageSettings, as: Self.imageKey) }
    }
    var pdfSettings: PDFSettings {
        didSet { save(pdfSettings, as: Self.pdfKey) }
    }
    var gifSettings: GIFSettings {
        didSet { save(gifSettings, as: Self.gifKey) }
    }
    /// Whether each finished copy takes its original's place, the original going to the Trash.
    var replacesOriginals: Bool {
        didSet { defaults.set(replacesOriginals, forKey: Self.replacesKey) }
    }

    /// How many compress at once. Apple silicon's media engines handle two well.
    @ObservationIgnored var parallel = 2
    @ObservationIgnored private let compressor: any MediaCompressing
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let trash: @Sendable (URL) throws -> Void
    @ObservationIgnored private var tasks: [CompressJob.ID: Task<Void, Never>] = [:]
    /// Where running jobs write, so two never pick the same name.
    @ObservationIgnored private var reserved: Set<URL> = []

    private static let videoKey = "compress.videoSettings"
    private static let imageKey = "compress.imageSettings"
    private static let pdfKey = "compress.pdfSettings"
    private static let gifKey = "compress.gifSettings"
    private static let replacesKey = "compress.replacesOriginals"

    nonisolated static let moveToTrash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    init(
        compressor: any MediaCompressing = LiveMediaCompressor(),
        defaults: UserDefaults = .standard,
        trash: @escaping @Sendable (URL) throws -> Void = CompressModel.moveToTrash
    ) {
        self.compressor = compressor
        self.defaults = defaults
        self.trash = trash
        replacesOriginals = defaults.bool(forKey: Self.replacesKey)
        videoSettings = Self.load(VideoSettings.self, from: defaults, key: Self.videoKey) ?? VideoSettings()
        imageSettings = Self.load(ImageSettings.self, from: defaults, key: Self.imageKey) ?? ImageSettings()
        pdfSettings = Self.load(PDFSettings.self, from: defaults, key: Self.pdfKey) ?? PDFSettings()
        gifSettings = Self.load(GIFSettings.self, from: defaults, key: Self.gifKey) ?? GIFSettings()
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

    /// About how big a video's compressed copy will be with the current options, from the
    /// same math the encoder uses. Nil for pictures and PDFs, and until a video's details are read.
    func estimate(for job: CompressJob) -> Int64? {
        guard job.kind == .video, !gifSettings.makesGIFs, let details = job.details, let duration = details.duration, duration > 0 else { return nil }
        let size = VideoMath.outputSize(for: details.size, maxShortSide: videoSettings.maxShortSide)
        let rate = VideoMath.frameRate(source: details.frameRate ?? 30, max: videoSettings.maxFrameRate)
        let sourceBitRate = Float(Double(job.before) * 8 / duration)
        let video = VideoMath.videoBitRate(size: size, frameRate: rate, settings: videoSettings, sourceBitRate: sourceBitRate)
        let audio = videoSettings.removesAudio ? 0 : VideoMath.audioBitRate(videoSettings.quality)
        return min(Int64(Double(video + audio) * duration / 8), job.before)
    }

    /// Adds the videos, pictures, and PDFs among `urls` that aren't in the list yet. Returns how many
    /// were added.
    @discardableResult
    func add(_ urls: [URL]) -> Int {
        var added = 0
        for url in urls.map(\.standardizedFileURL) {
            guard let kind = Self.kind(of: url),
                  !jobs.contains(where: { $0.source == url && !$0.state.isFinished })
            else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            let job = CompressJob(source: url, kind: kind, before: size)
            jobs.append(job)
            added += 1
            Task {
                let details = switch kind {
                case .video: await MediaDetails.loadVideo(url)
                case .image: await MediaDetails.loadImage(url)
                case .pdf: await MediaDetails.loadPDF(url)
                case .gif: await MediaDetails.loadGIF(url)
                }
                update(job.id) { $0.details = details }
            }
        }
        return added
    }

    /// A movie is a video, a GIF is a GIF, and a picture macOS can read is an image, except
    /// drawings like SVG.
    static func kind(of url: URL) -> CompressJob.Kind? {
        guard url.isFileURL, !url.hasDirectoryPath, let type = UTType(filenameExtension: url.pathExtension) else { return nil }
        if type.conforms(to: .movie) { return .video }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .gif) { return .gif }
        if type.conforms(to: .image), !type.conforms(to: .gif), !type.conforms(to: .svg), readableImageTypes.contains(type.identifier) {
            return .image
        }
        return nil
    }

    private static let readableImageTypes = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])

    /// Starts every file that's ready, a couple at a time.
    func compressAll() {
        for index in jobs.indices where jobs[index].state == .ready {
            jobs[index].state = .waiting
        }
        startNext()
    }

    /// Tries a failed or canceled file again.
    func retry(_ id: CompressJob.ID) {
        update(id) { $0.state = .waiting }
        startNext()
    }

    /// Stops a file that's compressing or waiting; what it wrote is removed.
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

    /// Takes a file off the list, stopping it first. Files already written stay.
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
        let destination = destination(for: job)
        reserved.insert(destination)
        update(job.id) { $0.state = .compressing(0) }
        let videoSettings = videoSettings
        let imageSettings = imageSettings
        let pdfSettings = pdfSettings
        let gifSettings = gifSettings
        let converts = converts(job)
        let replaces = replacesOriginals
        let compressor = compressor
        let trash = trash
        tasks[job.id] = Task {
            let state: CompressJob.State
            do {
                let report: @Sendable (Double) -> Void = { value in
                    Task { @MainActor in self.progress(job.id, value) }
                }
                switch job.kind {
                case .video where !gifSettings.makesGIFs:
                    try await compressor.compress(job.source, to: destination, settings: videoSettings, progress: report)
                case .video, .gif:
                    try await compressor.convert(job.source, to: destination, video: videoSettings, gif: gifSettings, progress: report)
                case .image:
                    try await compressor.compress(job.source, to: destination, settings: imageSettings)
                case .pdf:
                    try await compressor.compress(job.source, to: destination, settings: pdfSettings)
                }
                let after = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                // A conversion keeps its result at any size; a GIF is often bigger than its video.
                if !converts, after >= job.before, job.before > 0 {
                    try? FileManager.default.removeItem(at: destination)
                    state = .alreadySmall
                } else {
                    let output = replaces ? await Self.replace(job.source, with: destination, trash: trash) : destination
                    state = .done(output: output, after: after)
                }
            } catch {
                // AVFoundation reports a stop in its own words, so a canceled task decides.
                state = Task.isCancelled || error is CancellationError
                    ? .canceled
                    : .failed(error.localizedDescription, canRetry: Self.canRetry(after: error))
            }
            reserved.remove(destination)
            tasks[job.id] = nil
            update(job.id) { $0.state = state }
            startNext()
        }
    }

    /// Moves the original to the Trash and gives the copy its name, with the copy's own
    /// extension. If the original can't go to the Trash, or the name is taken (a "Clip.mp4"
    /// already beside "Clip.mov"), the copy keeps the name it has.
    @concurrent
    private static func replace(_ original: URL, with copy: URL, trash: @Sendable (URL) throws -> Void) async -> URL {
        guard (try? trash(original)) != nil else { return copy }
        let target = original.deletingPathExtension().appendingPathExtension(copy.pathExtension)
        guard !FileManager.default.fileExists(atPath: target.path),
              (try? FileManager.default.moveItem(at: copy, to: target)) != nil
        else { return copy }
        return target
    }

    /// Whether `job` turns into another kind of file: a video into a GIF, or a GIF into a video.
    func converts(_ job: CompressJob) -> Bool {
        switch job.kind {
        case .video: gifSettings.makesGIFs
        case .gif: !gifSettings.makesGIFs
        case .image, .pdf: false
        }
    }

    /// False when the file itself is the reason, like a PDF with a password or a file with no
    /// video in it; true for anything that might go differently next time.
    static func canRetry(after error: any Error) -> Bool {
        switch error {
        case VideoCompressor.Failure.noVideo, VideoCompressor.Failure.unreadable,
             ImageCompressor.Failure.unreadable,
             PDFCompressor.Failure.unreadable, PDFCompressor.Failure.protected,
             GIFConverter.Failure.unreadable, GIFConverter.Failure.noVideo:
            false
        default:
            true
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
    private func destination(for job: CompressJob) -> URL {
        let folder = job.source.deletingLastPathComponent()
        let name = job.source.deletingPathExtension().lastPathComponent
        let ext = switch job.kind {
        case .video: gifSettings.makesGIFs ? "gif" : videoSettings.container.pathExtension
        case .image: ImageMath.pathExtension(for: job.source, format: imageSettings.format)
        case .pdf: job.source.pathExtension
        case .gif: gifSettings.makesGIFs ? "gif" : videoSettings.container.pathExtension
        }
        var number = 1
        while true {
            let suffix = number == 1 ? String(localized: "Compressed") : String(localized: "Compressed \(number)")
            let url = folder.appendingPathComponent("\(name) (\(suffix)).\(ext)")
            if !reserved.contains(url), !FileManager.default.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }

    private func save(_ value: some Encodable, as key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    private static func load<Value: Decodable>(_ type: Value.Type, from defaults: UserDefaults, key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
