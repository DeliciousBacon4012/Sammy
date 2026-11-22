import XCTest
@testable import Sammy

@MainActor
final class LoginItemTests: XCTestCase {
    private final class FakeController: LoginItemControlling {
        var isEnabled = false
        var needsApproval = false
        var refuses = false

        func setEnabled(_ on: Bool) throws {
            if refuses { throw CocoaError(.featureUnsupported) }
            isEnabled = on
        }
    }

    func testTurnsOnAndOff() {
        let controller = FakeController()
        let item = LoginItem(controller: controller)
        item.setEnabled(true)
        XCTAssertTrue(item.isEnabled)
        item.setEnabled(false)
        XCTAssertFalse(item.isEnabled)
        XCTAssertNil(item.errorMessage)
    }

    func testARefusalSaysSoAndShowsTheRealState() {
        let controller = FakeController()
        controller.refuses = true
        let item = LoginItem(controller: controller)
        item.setEnabled(true)
        XCTAssertFalse(item.isEnabled, "The switch goes back to what macOS says")
        XCTAssertNotNil(item.errorMessage)
    }
}
