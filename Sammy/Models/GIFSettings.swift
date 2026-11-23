import CoreGraphics
import Foundation
import ImageIO

/// How Compress handles GIFs. Normally a GIF becomes a far smaller video; with `makesGIFs`,
/// videos become GIFs instead, and GIFs become smaller GIFs.
nonisolated struct GIFSettings: Hashable, Codable, Sendable {
    var makesGIFs = false
    /// The longer side at most, in pixels; nil keeps the size.
    var maxSide: Int? = 480
    /// Frames each second at most.
    var frameRate = 15

    static let sides = [800, 640, 480, 320]
    static let frameRates = [24, 15, 10]
}

/// The timing behind a GIF.
nonisolated enum GIFMath {
    /// How long a frame shows. Like browsers, a delay under a hundredth of a second counts as
    /// a tenth, since old GIFs used 0 to mean "as fast as you like".
    static func delay(_ properties: [CFString: Any]?) -> Double {
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let delay = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
        return delay < 0.011 ? 0.1 : delay
    }

    /// The frames to keep at no more than `frameRate` a second, each with how long it shows
    /// now. Dropped frames' time goes to the frame before them, so the whole runs as long as
    /// before. Kept frames fall on a grid, so a steady GIF stays steady.
    static func keptFrames(delays: [Double], frameRate: Int?) -> [(index: Int, delay: Double)] {
        guard let frameRate, frameRate > 0 else { return delays.enumerated().map { ($0.offset, $0.element) } }
        let step = 1 / Double(frameRate)
        var starts: [(index: Int, time: Double)] = []
        var time = 0.0
        var next: Double?
        for (index, delay) in delays.enumerated() {
            defer { time += delay }
            if let next, time < next - 0.0005 { continue }
            starts.append((index, time))
            // Back on the grid after each kept frame, or from this one after a long frame.
            next = next.map { time < $0 + step ? $0 + step : time + step } ?? time + step
        }
        let ends = starts.dropFirst().map(\.time) + [time]
        return zip(starts, ends).map { start, end in (start.index, end - start.time) }
    }

    /// GIFs keep time in hundredths of a second, so 15 frames a second can't show 1/15 each.
    /// Rounding where each frame ends, not each delay, keeps the whole on time: 0.07, 0.06,
    /// 0.07, … and ten seconds still run ten.
    static func hundredths(_ delays: [Double]) -> [Double] {
        var time = 0.0
        var shown = 0
        return delays.map { delay in
            time += delay
            let end = Int((time * 100).rounded())
            defer { shown = end }
            return Double(end - shown) / 100
        }
    }
}
