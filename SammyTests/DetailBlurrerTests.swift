import AppKit
import AVFoundation
import Vision
import XCTest
@testable import Sammy

final class DetailBlurrerTests: XCTestCase {
    private var folder: URL!
    private var vision: VisionTestLock!

    override func setUp() async throws {
        vision = VisionTestLock()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyBlur-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        vision.release()
    }

    /// A white picture with three lines of black text, like a screenshot of a message.
    private func screenshot(_ lines: [String]) throws -> URL {
        let size = NSSize(width: 900, height: 120 * lines.count)
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor.white.setFill()
            rect.fill()
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: NSPoint(x: 30, y: 30 + index * 120), withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
            }
            return true
        }
        let url = folder.appendingPathComponent("Shot.png")
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try rep.representation(using: .png, properties: [:])!.write(to: url)
        return url
    }

    func testFindsPrivateText() {
        let found = DetailBlurrer.matches(in: "Write to jane.doe@example.com or call (415) 555-0132, see apple.com")
        XCTAssertEqual(found.map(\.kind), [.email, .phone])
        XCTAssertTrue(DetailBlurrer.matches(in: "Meeting at 3 about the budget").isEmpty)
    }

    /// The email and phone lines are covered and can't be read again; the plain line stays.
    func testCoversTextInPictures() throws {
        let source = try screenshot(["Lunch is at noon", "jane.doe@example.com", "Call (415) 555-0132"])
        let destination = folder.appendingPathComponent("Shot (Blurred).png")
        let covered = try DetailBlurrer.blurImage(at: source, to: destination)
        XCTAssertEqual(Set(covered.map(\.kind)), [.email, .phone])

        let result = try XCTUnwrap(CGImageSourceCreateWithURL(destination as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let request = VNRecognizeTextRequest()
        try VNImageRequestHandler(cgImage: result).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        XCTAssertTrue(text.contains("Lunch"), text)
        XCTAssertFalse(text.contains("example"), text)
        XCTAssertFalse(text.contains("555"), text)
    }

    func testRefusesWhatIsNotAPicture() throws {
        let file = folder.appendingPathComponent("notes.png")
        try Data("not a picture".utf8).write(to: file)
        XCTAssertThrowsError(try DetailBlurrer.blurImage(at: file, to: folder.appendingPathComponent("out.png")))
    }

    /// Every frame of a video has its email covered, and the copy is as long as the original.
    func testCoversTextInVideos() async throws {
        let shot = try screenshot(["jane.doe@example.com"])
        let frameImage = try XCTUnwrap(CGImageSourceCreateWithURL(shot as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let source = folder.appendingPathComponent("Clip.mov")
        let writer = try AVAssetWriter(outputURL: source, fileType: .mov)
        let (width, height) = (frameImage.width, frameImage.height)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<15 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            context?.draw(frameImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 15)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)

        let destination = folder.appendingPathComponent("Clip (Blurred).mov")
        try await DetailBlurrer.blurVideo(at: source, to: destination)
        let result = AVURLAsset(url: destination)
        let duration = try await result.load(.duration).seconds
        XCTAssertEqual(duration, 1, accuracy: 0.1)
        let generator = AVAssetImageGenerator(asset: result)
        let (frame, _) = try await generator.image(at: CMTime(value: 7, timescale: 15))
        let request = VNRecognizeTextRequest()
        try VNImageRequestHandler(cgImage: frame).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        XCTAssertFalse(text.contains("example"), text)
    }

    /// Blur Details takes pictures and videos only, names the copy "(Blurred)", and counts what it covered.
    @MainActor
    func testBlurDetailsScreen() async throws {
        let shot = try screenshot(["Call (415) 555-0132"])
        let pdf = folder.appendingPathComponent("Report.pdf")
        try Data("%PDF-1.4".utf8).write(to: pdf)
        let model = ScrubModel(mode: .blur, trash: FolderTrash(folder: folder.appendingPathComponent("Trash")))
        XCTAssertEqual(model.add([shot, pdf]), 1)
        await model.waitUntilDone()
        let job = try XCTUnwrap(model.jobs.first)
        XCTAssertEqual(job.state, .done(folder.appendingPathComponent("Shot (Blurred).png")))
        XCTAssertEqual(job.covered, 1)
    }
}
