import XCTest
@testable import Sammy

/// Sammy's own updates. The tests run inside the app, so they must never reach the real feed.
@MainActor
final class UpdaterTests: XCTestCase {
    func testTestsNeverCheckForUpdates() {
        XCTAssertFalse(Updater(isDryRun: false).isAvailable)
        XCTAssertFalse(Updater(isDryRun: true).isAvailable)
    }

    func testTheFeedAndKeyAreInTheApp() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let feed = try XCTUnwrap(info["SUFeedURL"] as? String)
        XCTAssertTrue(feed.hasPrefix("https://"))
        XCTAssertTrue(feed.hasSuffix("/appcast.xml"))
        XCTAssertEqual((info["SUPublicEDKey"] as? String)?.count, 44)
        XCTAssertEqual(info["SUVerifyUpdateBeforeExtraction"] as? Bool, true)
    }
}
