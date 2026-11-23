import Foundation

/// How Compress makes a PDF smaller. Only the pictures inside change; text and drawings stay
/// sharp and searchable.
nonisolated struct PDFSettings: Hashable, Codable, Sendable {
    var quality: Quality = .balanced

    /// The same three steps as video and images.
    typealias Quality = VideoSettings.Quality
}

/// The numbers behind a compressed PDF.
nonisolated enum PDFMath {
    /// Pictures are scaled to `resolution` dots per inch on the page, at most `maxSide` pixels
    /// across, and saved as JPEG at `jpegQuality`. Preview's Reduce File Size uses 144, 2400,
    /// and 0.7, a little sharper than Balanced.
    static func pictures(_ quality: PDFSettings.Quality) -> (resolution: Int, maxSide: Int, jpegQuality: Double) {
        switch quality {
        case .smaller: (110, 1600, 0.5)
        case .balanced: (150, 2400, 0.65)
        case .best: (220, 3600, 0.8)
        }
    }

    /// A Quartz filter like Preview's Reduce File Size, in the same format as the one in
    /// /System/Library/Filters.
    static func filterProperties(_ quality: PDFSettings.Quality) -> [String: Any] {
        let pictures = pictures(quality)
        return [
            "Name": "Sammy",
            "FilterType": 1,
            "Domains": ["Applications": true],
            "FilterData": [
                "ColorSettings": [
                    "ImageSettings": [
                        "Compression Quality": pictures.jpegQuality,
                        "ImageCompression": "ImageJPEGCompress",
                        "ImageScaleSettings": [
                            "ImageResolution": pictures.resolution,
                            "ImageScaleInterpolate": true,
                            "ImageSizeMax": pictures.maxSide,
                            "ImageSizeMin": 0,
                        ],
                    ],
                ],
            ],
        ]
    }
}
