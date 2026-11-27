import XCTest
@testable import Sammy

/// What Apple's on-device model is told about a finding: the facts, and nothing from elsewhere.
final class FindingExplainerTests: XCTestCase {
    func testSuspiciousPromptHasOnlyTheFacts() {
        let home = NSHomeDirectory()
        let finding = SuspiciousFinding(
            id: "x", name: "com.example.helper", source: .startupItem,
            detail: "\(home)/.local/helper", url: URL(fileURLWithPath: "\(home)/Library/LaunchAgents/com.example.helper.plist"),
            rules: [.notSigned, .hiddenPlace]
        )
        let prompt = FindingExplainer.prompt(for: finding)
        XCTAssertTrue(prompt.contains("Item: com.example.helper"))
        XCTAssertTrue(prompt.contains("starts on its own"))
        XCTAssertTrue(prompt.contains("Detail: ~/.local/helper"))
        XCTAssertTrue(prompt.contains("Location: ~/Library/LaunchAgents/com.example.helper.plist"))
        XCTAssertTrue(prompt.contains("Signed by: no one"))
        XCTAssertTrue(prompt.contains("- \(SuspicionRule.notSigned.title): \(SuspicionRule.notSigned.detail)"))
        XCTAssertTrue(prompt.contains("- \(SuspicionRule.hiddenPlace.title):"))
        XCTAssertFalse(prompt.contains(home), "The home folder's path, with the account name, stays out")
    }

    func testMalwarePromptNamesTheMalware() {
        let finding = MalwareFinding(
            url: URL(fileURLWithPath: "\(NSHomeDirectory())/Downloads/thing.dmg"),
            matches: [.init(rule: "XProtect_MACOS_ADLOAD_A", name: "MACOS.ADLOAD"), .init(rule: "XProtect_Other")]
        )
        let prompt = FindingExplainer.prompt(for: finding)
        XCTAssertTrue(prompt.contains("Item: thing.dmg"))
        XCTAssertTrue(prompt.contains("Location: ~/Downloads"))
        XCTAssertTrue(prompt.contains("- ADLOAD"))
        XCTAssertTrue(prompt.contains("- XProtect_Other"))
        XCTAssertFalse(prompt.contains(NSHomeDirectory()))
    }

    func testInstructionsKeepTheModelToExplaining() {
        XCTAssertTrue(FindingExplainer.instructions.contains("Use only the facts given"))
        XCTAssertTrue(FindingExplainer.instructions.contains("Don't say whether it's malware"))
    }
}
