import XCTest
@testable import Sammy

/// A list Sammy can't read is kept beside the new one, never replaced by it.
final class UnreadableFileTests: XCTestCase {
    func testAnUnreadableListIsKept() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Unreadable-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let damaged = Data("[{\"half\":".utf8)
        for name in ["History", "Removals"] {
            let url = folder.appendingPathComponent("\(name).json")
            try damaged.write(to: url)
            if name == "History" {
                let read = await HistoryFile(url: url).load()
                XCTAssertTrue(read.isEmpty)
                await HistoryFile(url: url).save([])
            } else {
                let read = await RemovalLog(url: url).load()
                XCTAssertTrue(read.isEmpty)
                await RemovalLog(url: url).save([])
            }
            let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("\(name) (Unreadable ") }
            XCTAssertEqual(kept.count, 1)
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(kept.first)), damaged)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }
    }
}
