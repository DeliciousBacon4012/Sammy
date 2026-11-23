import Foundation
import UniformTypeIdentifiers

/// How Compress makes a picture smaller.
nonisolated struct ImageSettings: Hashable, Codable, Sendable {
    var format: Format = .original
    var quality: Quality = .balanced
    /// The longer side at most, in pixels; nil keeps the size.
    var maxLongSide: Int?
    var removesLocation = true
    /// The camera's make, model, lens, serial numbers, owner, and maker notes.
    var removesCameraDetails = true

    /// The same three steps as video.
    typealias Quality = VideoSettings.Quality

    /// Longer sides offered: 4K, 1440p, 1080p, and 720p screens across.
    static let longSides = [3840, 2560, 1920, 1280]

    enum Format: String, CaseIterable, Identifiable, Codable, Sendable {
        /// Each picture stays in its own format; one macOS can't write becomes JPEG.
        case original
        /// About half the size of JPEG, and keeps HDR. Opens on Apple devices and most others.
        case heic
        /// Opens everywhere.
        case jpeg
        /// Lossless, so only a smaller size makes it smaller.
        case png
        case tiff

        var id: String { rawValue }
        var title: String {
            switch self {
            case .original: String(localized: "Same as Original")
            case .heic: "HEIC"
            case .jpeg: "JPEG"
            case .png: "PNG"
            case .tiff: "TIFF"
            }
        }

        var type: UTType? {
            switch self {
            case .original: nil
            case .heic: .heic
            case .jpeg: .jpeg
            case .png: .png
            case .tiff: .tiff
            }
        }
    }
}

/// The choices behind a compressed picture.
nonisolated enum ImageMath {
    /// What Compress writes: HEIC, JPEG, PNG, or TIFF.
    static let writableTypes: [UTType] = [.heic, .jpeg, .png, .tiff]

    /// The format a picture of `source`'s type becomes.
    static func outputType(for source: UTType?, format: ImageSettings.Format) -> UTType {
        if let type = format.type { return type }
        guard let source else { return .jpeg }
        if source == .heif { return .heic }
        return writableTypes.first { source.conforms(to: $0) } ?? .jpeg
    }

    /// The copy's extension: the original's when the format stays, as it was typed.
    static func pathExtension(for source: URL, format: ImageSettings.Format) -> String {
        let sourceType = UTType(filenameExtension: source.pathExtension)
        let type = outputType(for: sourceType, format: format)
        if sourceType == type { return source.pathExtension }
        return type == .jpeg ? "jpg" : type.preferredFilenameExtension ?? "jpg"
    }

    /// ImageIO's lossy quality, from 0 to 1. Against a camera's JPEG, JPEG saves about 60%,
    /// 35%, and 20%; HEIC at the same values comes out smaller still.
    static func compressionQuality(_ quality: ImageSettings.Quality) -> Double {
        switch quality {
        case .smaller: 0.6
        case .balanced: 0.75
        case .best: 0.88
        }
    }
}
