import CoreGraphics
import Foundation
import Vision

/// What a photo looks like to Vision, as a list of numbers; two prints a short distance apart
/// are the same scene. Made on this Mac from a small copy of the photo.
nonisolated struct FeaturePrint: @unchecked Sendable {
    /// Vision's observation isn't marked Sendable; it's never changed once made.
    let observation: VNFeaturePrintObservation

    @concurrent static func make(_ image: CGImage) async -> FeaturePrint? {
        let request = VNGenerateImageFeaturePrintRequest()
        guard (try? VisionRetry.perform([request], { try VNImageRequestHandler(cgImage: image).perform([request]) })) != nil,
              let observation = request.results?.first else { return nil }
        return FeaturePrint(observation: observation)
    }

    func distance(to other: FeaturePrint) -> Float {
        var distance = Float.greatestFiniteMagnitude
        try? observation.computeDistance(&distance, to: other.observation)
        return distance
    }
}

/// Near-duplicate photos: the same scene shot again, edited, re-saved, or reframed a little.
nonisolated enum PhotoSimilarity {
    /// Measured on Apple's own desktop photos, each at 300 pixels: brightened, cropped,
    /// re-saved, and slightly reframed copies came within 0.42; different photos, even of
    /// similar coastlines, were 0.66 apart or more.
    static let threshold: Float = 0.45
    /// Near-duplicates are shot within moments of each other, and an edited copy keeps the
    /// date it was taken, so only photos this close in time are compared, not every pair.
    static let window: TimeInterval = 10 * 60
    /// The size of the copy each print is made from.
    static let side: CGFloat = 300

    /// Sets of photos that look alike, most space to win back first; in each set the largest
    /// photo comes first, as the one to keep. Videos, screenshots, and undated items are left
    /// out, and a print is made only for photos with another photo close in time.
    static func groups(in items: [PhotoItem], print: (String) async -> FeaturePrint?) async -> [[PhotoItem]] {
        let photos = items.filter { $0.kind == .photo && $0.created != nil }.sorted { $0.created! < $1.created! }
        var prints: [FeaturePrint?] = Array(repeating: nil, count: photos.count)
        for index in photos.indices {
            if Task.isCancelled { return [] }
            let near = (index > 0 && close(photos[index - 1], photos[index])) || (index + 1 < photos.count && close(photos[index], photos[index + 1]))
            if near { prints[index] = await print(photos[index].id) }
        }
        var parent = Array(photos.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index { index = parent[index] }
            return index
        }
        var start = 0
        for later in photos.indices {
            while !close(photos[start], photos[later]) { start += 1 }
            guard let print = prints[later] else { continue }
            for earlier in start..<later {
                if let other = prints[earlier], print.distance(to: other) < threshold {
                    parent[root(later)] = root(earlier)
                }
            }
        }
        let sets = Dictionary(grouping: photos.indices, by: root).values.filter { $0.count > 1 }
            .map { $0.map { photos[$0] }.sorted(by: keepFirst) }
        return sets.sorted { PhotoDuplicates.extra($0) > PhotoDuplicates.extra($1) }
    }

    private static func close(_ earlier: PhotoItem, _ later: PhotoItem) -> Bool {
        later.created!.timeIntervalSince(earlier.created!) <= window
    }

    /// The most pixels, then the biggest file, then the oldest.
    private static func keepFirst(_ a: PhotoItem, _ b: PhotoItem) -> Bool {
        let pixels = (a.pixelWidth * a.pixelHeight, b.pixelWidth * b.pixelHeight)
        if pixels.0 != pixels.1 { return pixels.0 > pixels.1 }
        if (a.size ?? 0) != (b.size ?? 0) { return (a.size ?? 0) > (b.size ?? 0) }
        return a.created! < b.created!
    }
}
