import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Sammy

/// Cutting the subject out of made-up pictures; Vision runs on this Mac.
final class CutOutTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("CutOutTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    @MainActor
    func testCutsOutTheSubjectOnATransparentBackground() async throws {
        let vision = VisionTestLock()
        defer { vision.release() }
        let photo = base.appendingPathComponent("Ball.jpg")
        try PictureText.write(try Self.picture(withBall: true), as: .jpeg, to: photo)
        let blank = base.appendingPathComponent("Wall.jpg")
        try PictureText.write(try Self.picture(withBall: false), as: .jpeg, to: blank)

        let model = CutOutModel()
        XCTAssertEqual(model.add([photo, blank, base.appendingPathComponent("Notes.pdf")]), 2)
        await model.waitUntilDone()
        guard case .done(let cutout) = model.jobs[0].state else { return XCTFail("\(model.jobs[0].state)") }
        XCTAssertEqual(cutout.lastPathComponent, "Ball (Cut Out).png")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(cutout as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        // Cropped to the ball, with see-through corners.
        XCTAssertLessThan(image.width, 800)
        XCTAssertLessThan(image.height, 600)
        XCTAssertNotEqual(image.alphaInfo, .none)
        XCTAssertEqual(try Self.alpha(of: image, x: 0, y: 0), 0)
        XCTAssertEqual(model.jobs[1].state, .failed(String(localized: "Sammy didn't find a subject to cut out.")))
    }

    @MainActor
    func testGrayPicturesAreCutOutToo() async throws {
        let vision = VisionTestLock()
        defer { vision.release() }
        let color = try Self.picture(withBall: true)
        let gray = try XCTUnwrap(CGContext(data: nil, width: color.width, height: color.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        gray.draw(color, in: CGRect(x: 0, y: 0, width: color.width, height: color.height))
        let photo = base.appendingPathComponent("Gray Ball.jpg")
        try PictureText.write(try XCTUnwrap(gray.makeImage()), as: .jpeg, to: photo)

        let model = CutOutModel()
        model.add([photo])
        await model.waitUntilDone()
        guard case .done(let cutout) = model.jobs[0].state else { return XCTFail("\(model.jobs[0].state)") }
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithURL(cutout as CFURL, nil)), 0, nil))
        XCTAssertEqual(try Self.alpha(of: image, x: 0, y: 0), 0)
    }

    /// A pale wall, with a red ball in front or not.
    private static func picture(withBall: Bool) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.93, green: 0.93, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        if withBall {
            context.setFillColor(CGColor(red: 0.85, green: 0.1, blue: 0.1, alpha: 1))
            context.fillEllipse(in: CGRect(x: 250, y: 150, width: 300, height: 300))
        }
        return try XCTUnwrap(context.makeImage())
    }

    private static func alpha(of image: CGImage, x: Int, y: Int) throws -> UInt8 {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return pixel[3]
    }
}
