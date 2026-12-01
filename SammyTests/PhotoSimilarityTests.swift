import CoreImage
import UniformTypeIdentifiers
import XCTest
@testable import Sammy

/// Photos that look alike, from drawn scenes in a folder that stands in for the library; Vision
/// runs on this Mac and the real library is never read.
final class PhotoSimilarityTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoSimilarityTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    @MainActor
    func testFindsEditedCopiesTakenCloseTogether() async throws {
        let vision = VisionTestLock()
        defer { vision.release() }
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let sunset = try Self.sunset()
        try save(sunset, "Sunset.jpg", at: start)
        // Brightened, cropped a little, and smaller, half a minute later.
        let edit = CIImage(cgImage: sunset).cropped(to: CGRect(x: 60, y: 45, width: 1080, height: 810))
            .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: 0.08])
            .transformed(by: CGAffineTransform(scaleX: 0.8, y: 0.8))
        try save(try XCTUnwrap(CIContext().createCGImage(edit, from: edit.extent)), "Sunset edit.jpg", at: start.addingTimeInterval(30))
        try save(try Self.kitchen(), "Kitchen.jpg", at: start.addingTimeInterval(60))
        // The same scene hours later isn't compared.
        try save(sunset, "Sunset again.jpg", at: start.addingTimeInterval(3 * 3600))

        let model = PhotosCleanupModel(library: FolderPhotoLibrary(root: folder, trash: FolderTrash(folder: folder.appendingPathComponent("Trash"))))
        model.read()
        await model.waitUntilRead()
        model.tab = .similar
        model.compareIfNeeded()
        await model.waitUntilRead()
        XCTAssertEqual(model.similar?.map { $0.map { ($0.id as NSString).lastPathComponent } }, [["Sunset.jpg", "Sunset edit.jpg"]])

        // Select All but the Largest keeps the original.
        model.selectAll()
        XCTAssertEqual(model.selection.map { ($0 as NSString).lastPathComponent }, ["Sunset edit.jpg"])
    }

    private func save(_ image: CGImage, _ name: String, at date: Date) throws {
        let url = folder.appendingPathComponent(name)
        try PictureText.write(image, as: .jpeg, to: url)
        try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: url.path)
    }

    /// Sky, sun, hills, and a red house.
    private static func sunset() throws -> CGImage {
        let context = try canvas()
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let sky = CGGradient(colorsSpace: space, colors: [CGColor(red: 0.98, green: 0.6, blue: 0.3, alpha: 1), CGColor(red: 0.25, green: 0.35, blue: 0.7, alpha: 1)] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(sky, start: CGPoint(x: 0, y: 300), end: CGPoint(x: 0, y: 900), options: [])
        context.setFillColor(CGColor(red: 1, green: 0.85, blue: 0.4, alpha: 1))
        context.fillEllipse(in: CGRect(x: 760, y: 420, width: 180, height: 180))
        context.setFillColor(CGColor(red: 0.15, green: 0.45, blue: 0.2, alpha: 1))
        context.move(to: CGPoint(x: 0, y: 0))
        context.addLine(to: CGPoint(x: 0, y: 380))
        context.addCurve(to: CGPoint(x: 1200, y: 330), control1: CGPoint(x: 400, y: 520), control2: CGPoint(x: 800, y: 200))
        context.addLine(to: CGPoint(x: 1200, y: 0))
        context.fillPath()
        context.setFillColor(CGColor(red: 0.75, green: 0.15, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 250, y: 260, width: 220, height: 160))
        context.move(to: CGPoint(x: 230, y: 420))
        context.addLine(to: CGPoint(x: 360, y: 520))
        context.addLine(to: CGPoint(x: 490, y: 420))
        context.fillPath()
        return try XCTUnwrap(context.makeImage())
    }

    /// A striped wall, a wooden table, a plate, and lemons.
    private static func kitchen() throws -> CGImage {
        let context = try canvas()
        for stripe in 0..<12 {
            context.setFillColor(stripe.isMultiple(of: 2) ? CGColor(red: 0.9, green: 0.92, blue: 0.85, alpha: 1) : CGColor(red: 0.55, green: 0.7, blue: 0.65, alpha: 1))
            context.fill(CGRect(x: stripe * 100, y: 350, width: 100, height: 550))
        }
        context.setFillColor(CGColor(red: 0.5, green: 0.32, blue: 0.18, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 350))
        context.setFillColor(CGColor(gray: 0.97, alpha: 1))
        context.fillEllipse(in: CGRect(x: 380, y: 80, width: 440, height: 200))
        context.setFillColor(CGColor(red: 0.98, green: 0.85, blue: 0.1, alpha: 1))
        for x in [480, 580, 680] { context.fillEllipse(in: CGRect(x: x, y: 150, width: 90, height: 70)) }
        return try XCTUnwrap(context.makeImage())
    }

    private static func canvas() throws -> CGContext {
        try XCTUnwrap(CGContext(data: nil, width: 1200, height: 900, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }
}
