import XCTest
@testable import Sammy

final class SystemStatusTests: XCTestCase {
    private func output(_ text: String) -> CommandOutput { CommandOutput(status: 0, text: text) }

    func testFileVault() {
        XCTAssertEqual(SystemStatus.fileVaultIsOn(output("FileVault is On.\n")), true)
        XCTAssertEqual(SystemStatus.fileVaultIsOn(output("FileVault is Off.\n")), false)
        XCTAssertEqual(SystemStatus.fileVaultIsOn(output("FileVault is On.\nEncryption in progress: Percent completed = 12.3\n")), true)
        XCTAssertEqual(SystemStatus.fileVaultIsOn(output("FileVault is Off.\nDeferred enablement appears to be active for user 'test'.\n")), false)
        XCTAssertNil(SystemStatus.fileVaultIsOn(output("Error: unexpected answer\n")))
    }

    /// A custom configuration has some protections off, so it doesn't count as on.
    func testIntegrityProtection() {
        XCTAssertEqual(SystemStatus.integrityProtectionIsOn(output("System Integrity Protection status: enabled.\n")), true)
        XCTAssertEqual(SystemStatus.integrityProtectionIsOn(output("System Integrity Protection status: disabled.\n")), false)
        let custom = """
        System Integrity Protection status: unknown (Custom Configuration).

        Configuration:
        \tApple Internal: disabled
        \tKext Signing: enabled
        \tFilesystem Protections: disabled
        """
        XCTAssertEqual(SystemStatus.integrityProtectionIsOn(output(custom)), false)
        XCTAssertNil(SystemStatus.integrityProtectionIsOn(output("")))
    }

    func testAccountTypeIsRead() {
        XCTAssertNotNil(SystemStatus.currentUserIsAdministrator())
    }
}
