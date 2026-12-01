import CoreGraphics
import Foundation

/// How Compress makes a video smaller.
nonisolated struct VideoSettings: Hashable, Codable, Sendable {
    var codec: Codec = .hevc
    var quality: Quality = .balanced
    /// The shorter side at most, in pixels; nil keeps the size.
    var maxShortSide: Int?
    /// Frames each second at most; nil keeps the rate.
    var maxFrameRate: Int?
    var removesAudio = false
    var container: Container = .mp4

    /// Shorter sides offered: 4K, 1440p, 1080p, 720p, 480p.
    static let shortSides = [2160, 1440, 1080, 720, 480]
    static let frameRates = [60, 30, 24]

    enum Codec: String, CaseIterable, Identifiable, Codable, Sendable {
        /// Half the size of H.264 for the same picture; plays on Apple devices and most others since 2017.
        case hevc
        /// Plays everywhere.
        case h264

        var id: String { rawValue }
        var title: String {
            switch self {
            case .hevc: "HEVC"
            case .h264: "H.264"
            }
        }
    }

    enum Quality: String, CaseIterable, Identifiable, Codable, Sendable {
        case smaller, balanced, best

        var id: String { rawValue }
        var title: String {
            switch self {
            case .smaller: String(localized: "Smaller")
            case .balanced: String(localized: "Balanced")
            case .best: String(localized: "Best")
            }
        }
    }

    enum Container: String, CaseIterable, Identifiable, Codable, Sendable {
        case mp4, mov

        var id: String { rawValue }
        var title: String { rawValue.uppercased() }
        var pathExtension: String { rawValue }
    }
}

/// The numbers behind a compressed video: its size, frame rate, and bit rates.
nonisolated enum VideoMath {
    /// A size whose shorter side is at most `maxShortSide`, never larger than the source, in
    /// even numbers as 4:2:0 encoders want.
    static func outputSize(for size: CGSize, maxShortSide: Int?) -> CGSize {
        let width = abs(size.width), height = abs(size.height)
        let short = min(width, height)
        let scale = maxShortSide.map { short > CGFloat($0) ? CGFloat($0) / short : 1 } ?? 1
        func even(_ value: CGFloat) -> CGFloat { max(2, (value * scale / 2).rounded() * 2) }
        return CGSize(width: even(width), height: even(height))
    }

    /// The source's rate, or the cap when it's lower.
    static func frameRate(source: Float, max: Int?) -> Float {
        guard source > 0 else { return Float(max ?? 30) }
        return max.map { Swift.min(source, Float($0)) } ?? source
    }

    /// Bits for each pixel of each frame. HEVC needs about 60% of H.264 for the same picture;
    /// Best is about what an iPhone records.
    static func bitsPerPixel(_ codec: VideoSettings.Codec, _ quality: VideoSettings.Quality) -> Double {
        switch (codec, quality) {
        case (.hevc, .smaller): 0.035
        case (.hevc, .balanced): 0.06
        case (.hevc, .best): 0.10
        case (.h264, .smaller): 0.06
        case (.h264, .balanced): 0.10
        case (.h264, .best): 0.16
        }
    }

    /// The video's average bit rate. Frames past 30 a second cost half as much, since they
    /// change less from one to the next. Never more than 85% of the source's, so a video
    /// never grows, and never under 200 kbit/s.
    static func videoBitRate(size: CGSize, frameRate: Float, settings: VideoSettings, sourceBitRate: Float) -> Int {
        let rate = Double(frameRate)
        let motion = min(rate, 30) + max(rate - 30, 0) / 2
        var bits = Double(size.width * size.height) * motion * bitsPerPixel(settings.codec, settings.quality)
        if sourceBitRate > 0 { bits = min(bits, Double(sourceBitRate) * 0.85) }
        return Int(max(bits, 200_000))
    }

    static func audioBitRate(_ quality: VideoSettings.Quality) -> Int {
        switch quality {
        case .smaller: 96_000
        case .balanced: 128_000
        case .best: 192_000
        }
    }
}
