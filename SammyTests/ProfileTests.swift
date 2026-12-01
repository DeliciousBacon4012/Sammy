import XCTest
@testable import Sammy

/// The profile file: plain JSON that round-trips every kind of value.
final class ProfileTests: XCTestCase {
    func testRoundTripsAsReadableJSON() throws {
        let profile = Profile(
            settings: ["dock.autohide": .bool(true), "keyboard.keyRepeat": .int(2), "dock.autohideAnimation": .double(0.25), "screenshots.type": .string("png"), "dock.apps": .strings(["Safari", "Mail"])],
            saved: Date(timeIntervalSince1970: 1_780_000_000), macOS: "27.2"
        )
        let data = try profile.data()
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains(#""format" : "Sammy profile""#))
        XCTAssertTrue(text.contains(#""dock.autohide" : true"#), text)
        XCTAssertTrue(text.contains(#""dock.autohideAnimation" : 0.25"#), text)
        XCTAssertEqual(try Profile.read(data), profile)
    }

    func testRefusesOtherFilesAndNewerVersions() {
        XCTAssertThrowsError(try Profile.read(Data(#"{"name": "not a profile"}"#.utf8))) { XCTAssertEqual($0 as? Profile.Failure, .notAProfile) }
        XCTAssertThrowsError(try Profile.read(Data("not json".utf8))) { XCTAssertEqual($0 as? Profile.Failure, .notAProfile) }
        XCTAssertThrowsError(try Profile.read(Data(#"{"format": "Sammy profile", "version": 99, "settings": {}}"#.utf8))) { XCTAssertEqual($0 as? Profile.Failure, .newerVersion) }
    }

    /// JSON writes 1.0 as 1, so numbers come back in the type the setting stores.
    func testNumbersTakeTheSettingsType() throws {
        let slideIn = try XCTUnwrap(Catalog.setting("dock.autohideAnimation"))
        XCTAssertEqual(Value.int(1).shaped(like: slideIn), .double(1))
        XCTAssertEqual(Value.bool(true).shaped(like: slideIn), .bool(true))
        let repeatRate = try XCTUnwrap(Catalog.setting("keyboard.keyRepeat"))
        XCTAssertEqual(Value.double(2).shaped(like: repeatRate), .int(2))
        XCTAssertEqual(Value.double(2.5).shaped(like: repeatRate), .double(2.5))
    }
}
