import XCTest
@testable import Sammy

final class SammyTests: XCTestCase {
    /// The test host launches; real tests arrive with the settings catalog.
    func testAppLaunches() {
        XCTAssertEqual(Log.subsystem.hasPrefix("io.github.deliciousbacon4012.Sammy"), true)
    }
}
