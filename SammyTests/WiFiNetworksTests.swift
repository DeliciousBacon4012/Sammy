import XCTest
@testable import Sammy

@MainActor
final class WiFiNetworksTests: XCTestCase {
    private let ports = """
        Hardware Port: Wi-Fi
        Device: en0
        Ethernet Address: 8a:91:53:20:f6:8d

        VLAN Configurations
        ===================
        """
    private let preferred = "Preferred networks on en0:\n\tHome 5G\n\t Café \"Guest\"\n\tOffice\n"

    private func makeModel(admin: FakeAdminRunner, isDryRun: Bool) -> (WiFiNetworksModel, FakeCommands) {
        let commands = FakeCommands()
        commands.set(.networksetup, ["-listallhardwareports"], ports)
        commands.set(.networksetup, ["-listpreferredwirelessnetworks", "en0"], preferred)
        return (WiFiNetworksModel(service: WiFiNetworks(commands: commands, admin: admin), isDryRun: isDryRun), commands)
    }

    /// Names keep their spaces and quotes; only networksetup's tab goes.
    func testReadsSavedNetworks() async {
        XCTAssertEqual(WiFiNetworks.names(fromPreferred: preferred), ["Home 5G", " Café \"Guest\"", "Office"])
        XCTAssertEqual(WiFiNetworks.names(fromPreferred: "en9 is not a Wi-Fi interface.\n"), [])
        XCTAssertTrue(WiFiNetworks.isNetworkName("Home 5G"))
        XCTAssertFalse(WiFiNetworks.isNetworkName(""))
        XCTAssertFalse(WiFiNetworks.isNetworkName("two\nlines"))
        XCTAssertFalse(WiFiNetworks.isNetworkName(String(repeating: "a", count: 33)))
        XCTAssertEqual(AdminCommand.forgetWiFi(device: "en0", network: "Home 5G").arguments,
                       [["/usr/sbin/networksetup", "-removepreferredwirelessnetwork", "en0", "Home 5G"]])

        let (model, _) = makeModel(admin: FakeAdminRunner(), isDryRun: true)
        await model.read()
        XCTAssertEqual(model.device, "en0")
        XCTAssertEqual(model.networks.count, 3)
    }

    /// Forgetting asks once for all picked networks, in list order; a dry run drops them from the
    /// list, a canceled password changes nothing, and one macOS kept is named.
    func testForgets() async {
        let admin = FakeAdminRunner()
        let (model, _) = makeModel(admin: admin, isDryRun: true)
        await model.read()
        model.selection = ["Office", "Home 5G"]
        await model.forget(model.selection)
        XCTAssertEqual(admin.calls.count, 1)
        XCTAssertEqual(admin.calls[0].steps, [[.forgetWiFi(device: "en0", network: "Home 5G")], [.forgetWiFi(device: "en0", network: "Office")]])
        XCTAssertEqual(model.networks, [" Café \"Guest\""])
        XCTAssertTrue(model.selection.isEmpty)

        admin.answer = .canceled
        await model.forget([" Café \"Guest\""])
        XCTAssertEqual(model.networks.count, 1)
        XCTAssertNil(model.errorMessage)

        let live = FakeAdminRunner()
        live.answer = .results([true, false])
        let (other, _) = makeModel(admin: live, isDryRun: false)
        await other.read()
        await other.forget(["Home 5G", "Office"])
        XCTAssertNotNil(other.errorMessage)
        XCTAssertTrue(other.errorMessage?.contains("Office") == true)
        XCTAssertFalse(other.isForgetting)
    }
}
