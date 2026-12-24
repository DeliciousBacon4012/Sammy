import XCTest
@testable import Sammy

@MainActor
final class NetworkIdentityTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        // A suite named by a file path keeps test defaults out of ~/Library/Preferences.
        suite = FileManager.default.temporaryDirectory.appendingPathComponent("SammyNetwork-\(UUID().uuidString)").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    /// As an Apple silicon Mac with a USB adapter answers.
    private let hardwarePorts = """
        Hardware Port: Ethernet Adapter (en4)
        Device: en4
        Ethernet Address: 72:0a:d3:ac:d8:2a

        Hardware Port: Thunderbolt Bridge
        Device: bridge0
        Ethernet Address: 36:98:94:1f:11:40

        Hardware Port: Wi-Fi
        Device: en0
        Ethernet Address: 5c:e9:1e:71:96:b4

        Hardware Port: Thunderbolt 1
        Device: en1
        Ethernet Address: 36:98:94:1f:11:40

        Hardware Port: USB 10/100/1000 LAN
        Device: en7
        Ethernet Address: 00:E0:4C:68:01:02

        Hardware Port: iPhone USB
        Device: en8
        Ethernet Address: N/A

        VLAN Configurations
        ===================
        """

    private func ether(_ address: String) -> String {
        "en0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500\n\toptions=6460<TSO4,TSO6>\n\tether \(address)\n"
    }

    func testListsWiFiAndEthernetOnly() {
        let ports = NetworkInterfaces.ports(fromHardwarePorts: hardwarePorts)
        XCTAssertEqual(ports.map(\.device), ["en0", "en7"], "Wi-Fi first; internal adapters, Thunderbolt, and iPhone USB left out")
        XCTAssertEqual(ports.map(\.hardware), ["5c:e9:1e:71:96:b4", "00:e0:4c:68:01:02"])
        XCTAssertEqual(ports.map(\.isWiFi), [true, false])
        XCTAssertEqual(NetworkInterfaces.current(fromIfconfig: ether("8A:91:53:20:F6:8D")), "8a:91:53:20:f6:8d")
        XCTAssertNil(NetworkInterfaces.current(fromIfconfig: "ifconfig: interface en9 does not exist"))
        XCTAssertTrue(NetworkInterfaces.isDeviceName("en12"))
        XCTAssertFalse(NetworkInterfaces.isDeviceName("en0; rm"))
        XCTAssertFalse(NetworkInterfaces.isDeviceName("bridge0"))
    }

    func testMakesAddresses() {
        XCTAssertEqual(MACAddress.normalized("0:E0:4c:68:1:2"), "00:e0:4c:68:01:02")
        XCTAssertNil(MACAddress.normalized("00:e0:4c:68:01"))
        XCTAssertNil(MACAddress.normalized("00:e0:4c:68:01:zz"))
        XCTAssertTrue(MACAddress.isLocallyAdministered("8a:91:53:20:f6:8d"))
        XCTAssertFalse(MACAddress.isLocallyAdministered("5c:e9:1e:71:96:b4"))

        let wifi = NetworkInterface(name: "Wi-Fi", device: "en0", hardware: "5c:e9:1e:71:96:b4", current: "8a:91:53:20:f6:8d")
        for _ in 0..<200 {
            let same = MACAddress.random(for: wifi, style: .sameMaker)
            XCTAssertTrue(same.hasPrefix("5c:e9:1e:"), "Keeps the maker's half")
            XCTAssertNotEqual(same, wifi.hardware)
            XCTAssertEqual(MACAddress.normalized(same), same)
            let random = MACAddress.random(for: wifi, style: .random)
            let first = UInt8(random.prefix(2), radix: 16) ?? 0
            XCTAssertEqual(first & 0x03, 0x02, "Locally assigned, and for one device")
            XCTAssertNotEqual(random, wifi.current)
        }
    }

    /// Wi-Fi is turned off and on before the address is set; wired ports only need the address.
    /// Either way the step reads the address back as root.
    func testChangeCommands() {
        let wifi = AdminCommand.macAddress(device: "en0", address: "5c:e9:1e:00:00:01", isWiFi: true)
        let now = "a=$(/sbin/ifconfig en0 ether | /usr/bin/awk '/ether /{print $2}'); "
        XCTAssertEqual(wifi.arguments, [
            ["/usr/sbin/networksetup", "-setairportpower", "en0", "off"],
            ["/bin/sleep", "2"],
            ["/usr/sbin/networksetup", "-setairportpower", "en0", "on"],
            ["/bin/sleep", "2"],
            ["/sbin/ifconfig", "en0", "ether", "5c:e9:1e:00:00:01"],
            ["/usr/sbin/networksetup", "-detectnewhardware"],
            ["/bin/sleep", "3"],
            ["/bin/sh", "-c", now + "[ \"$a\" = \"5c:e9:1e:00:00:01\" ]"],
        ])
        XCTAssertEqual(AdminCommand.macAddress(device: "en7", address: "00:e0:4c:68:01:02", isWiFi: false, replaces: "00:e0:4c:00:00:09").arguments, [
            ["/sbin/ifconfig", "en7", "ether", "00:e0:4c:68:01:02"],
            ["/bin/sh", "-c", "a=$(/sbin/ifconfig en7 ether | /usr/bin/awk '/ether /{print $2}'); [ \"$a\" != \"00:e0:4c:00:00:09\" ] && [ \"$a\" != \"02:00:00:00:00:00\" ]"],
        ])
        let script = AdminScript.shell([[wifi]])
        XCTAssertTrue(script.contains("'/sbin/ifconfig' 'en0' 'ether' '5c:e9:1e:00:00:01'"))
        XCTAssertTrue(script.contains("'\\''/ether /{print $2}'\\''"), "The awk program's quotes survive the outer quoting")
    }

    /// The profile is one macOS takes, Set Up hands it over and waits, and reading finds it.
    func testEncryptedDNS() async throws {
        let data = try EncryptedDNS.quad9.profile()
        let profile = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(profile["PayloadScope"] as? String, "System")
        let payload = try XCTUnwrap((profile["PayloadContent"] as? [[String: Any]])?.first)
        XCTAssertEqual(payload["PayloadType"] as? String, "com.apple.dnsSettings.managed")
        let settings = try XCTUnwrap(payload["DNSSettings"] as? [String: Any])
        XCTAssertEqual(settings["DNSProtocol"] as? String, "HTTPS")
        XCTAssertEqual(settings["ServerURL"] as? String, "https://dns.quad9.net/dns-query")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyDNS-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let commands = FakeCommands()
        let list = ["SPConfigurationProfileDataType", "-json"]
        commands.set(.systemProfiler, list, "{}")
        var opened: [URL] = []
        let model = EncryptedDNSModel(commands: commands, isDryRun: false, folder: folder, open: { opened.append($0); return true })
        await model.read()
        XCTAssertNil(model.installed)
        model.choice = .cloudflare
        model.setUp()
        XCTAssertEqual(opened.map(\.pathExtension).first, "mobileconfig")
        XCTAssertEqual(opened.last, EncryptedDNSModel.settingsPage)
        XCTAssertEqual(model.waiting, .cloudflare)
        await model.read()
        XCTAssertEqual(model.waiting, .cloudflare, "Not approved yet")

        commands.set(.systemProfiler, list, #"{"spconfigprofile_payload_identifier" : "app.sammy.encrypted-dns.cloudflare"}"#)
        await model.read()
        XCTAssertEqual(model.installed, .cloudflare)
        XCTAssertNil(model.waiting)
        XCTAssertTrue(SuspicionRules.profiles(fromShow: "x[1] attribute: name: DNS\nx[1] attribute: profileIdentifier: app.sammy.encrypted-dns").isEmpty)
    }

    private func makeModel(commands: FakeCommands, admin: FakeAdminRunner, isDryRun: Bool = false) -> NetworkIdentityModel {
        commands.set(.networksetup, ["-listallhardwareports"], hardwarePorts)
        commands.set(.ifconfig, ["en7", "ether"], ether("00:e0:4c:68:01:02"))
        let model = NetworkIdentityModel(commands: commands, admin: admin, defaults: defaults, isDryRun: isDryRun)
        model.verifyDelay = .zero
        model.makeAddress = { _, _ in "5c:e9:1e:00:00:01" }
        return model
    }

    /// A change that sticks reads back as Sammy's; restoring Wi-Fi to macOS's private address counts as restored.
    func testRandomizesAndRestores() async {
        let commands = FakeCommands()
        commands.set(.ifconfig, ["en0", "ether"], ether("8a:91:53:20:f6:8d"))
        let admin = FakeAdminRunner()
        admin.onRun = { steps in
            guard case .macAddress(let device, let address, _, _) = steps.first?.first else { return }
            // macOS puts its private address back once Wi-Fi rejoins after a restore.
            let now = address == "5c:e9:1e:71:96:b4" ? "8a:91:53:20:f6:8d" : address
            commands.set(.ifconfig, [device, "ether"], self.ether(now))
        }
        let model = makeModel(commands: commands, admin: admin)
        await model.read()
        XCTAssertEqual(model.interfaces.map(\.device), ["en0", "en7"])
        let wifi = model.interfaces[0]
        XCTAssertEqual(model.origin(of: wifi), .privateWiFi)
        XCTAssertEqual(model.origin(of: model.interfaces[1]), .hardware)

        await model.randomize(wifi)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(admin.calls.first?.steps, [[.macAddress(device: "en0", address: "5c:e9:1e:00:00:01", isWiFi: true)]])
        XCTAssertEqual(model.interfaces[0].current, "5c:e9:1e:00:00:01")
        XCTAssertEqual(model.origin(of: model.interfaces[0]), .sammy)
        let relaunched = NetworkIdentityModel(commands: commands, admin: admin, defaults: defaults, isDryRun: false)
        await relaunched.read()
        XCTAssertEqual(relaunched.origin(of: relaunched.interfaces[0]), .sammy, "Remembered between launches")

        await model.restore(model.interfaces[0])
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(admin.calls.last?.steps, [[.macAddress(device: "en0", address: "5c:e9:1e:71:96:b4", isWiFi: true, replaces: "5c:e9:1e:00:00:01")]])
        XCTAssertEqual(model.origin(of: model.interfaces[0]), .privateWiFi)
    }

    /// When macOS hides the address in use, Sammy says so, trusts the administrator's own
    /// check (which reads it as root and doesn't count macOS's stand-in), and shows what it set
    /// until the Mac restarts.
    func testHiddenAddresses() async {
        let commands = FakeCommands()
        commands.set(.ifconfig, ["en0", "ether"], ether("02:00:00:00:00:00"))
        let admin = FakeAdminRunner()
        let model = makeModel(commands: commands, admin: admin)
        await model.read()
        let wifi = model.interfaces[0]
        XCTAssertNil(wifi.current)
        XCTAssertEqual(model.origin(of: wifi), .hidden)
        XCTAssertNil(model.shownAddress(of: wifi))

        await model.randomize(wifi)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.origin(of: model.interfaces[0]), .sammy)
        XCTAssertEqual(model.shownAddress(of: model.interfaces[0]), "5c:e9:1e:00:00:01")

        model.bootTime += 3_600
        XCTAssertEqual(model.origin(of: model.interfaces[0]), .hidden, "Forgotten once the Mac restarts")
        model.bootTime -= 3_600

        admin.answer = .results([false])
        await model.restore(model.interfaces[0])
        XCTAssertNotNil(model.errorMessage, "The administrator's check found the address still in use")
        XCTAssertEqual(admin.calls.last?.steps, [[.macAddress(device: "en0", address: "5c:e9:1e:71:96:b4", isWiFi: true, replaces: "5c:e9:1e:00:00:01")]])
    }

    /// When macOS keeps its own address, Sammy says so; a canceled password says nothing.
    func testSaysWhenMacOSDidNotKeepIt() async {
        let commands = FakeCommands()
        commands.set(.ifconfig, ["en0", "ether"], ether("8a:91:53:20:f6:8d"))
        let admin = FakeAdminRunner()
        let model = makeModel(commands: commands, admin: admin)
        await model.read()

        await model.randomize(model.interfaces[0])
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.origin(of: model.interfaces[0]), .privateWiFi)

        model.errorMessage = nil
        admin.answer = .canceled
        await model.randomize(model.interfaces[0])
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.changing)
    }

    /// A dry run asks the dry-run administrator, keeps the address in memory, and writes nothing.
    func testDryRunKeepsChangesInMemory() async {
        let commands = FakeCommands()
        commands.set(.ifconfig, ["en0", "ether"], ether("8a:91:53:20:f6:8d"))
        let model = makeModel(commands: commands, admin: FakeAdminRunner(), isDryRun: true)
        await model.read()
        await model.randomize(model.interfaces[1])
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.interfaces[1].current, "5c:e9:1e:00:00:01")
        XCTAssertEqual(model.origin(of: model.interfaces[1]), .sammy)
        XCTAssertNil(defaults.object(forKey: "network.setBySammy"))
    }

    /// The schedule: at login once per start, otherwise once each interval, and a restart is
    /// always due, since it puts the hardware address back.
    func testScheduleIsDue() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        XCTAssertFalse(AddressSchedule.never.isDue(last: nil, lastBoot: nil, now: start, bootTime: 1))
        XCTAssertTrue(AddressSchedule.atLogin.isDue(last: nil, lastBoot: nil, now: start, bootTime: 1))
        XCTAssertFalse(AddressSchedule.atLogin.isDue(last: start, lastBoot: 1, now: start.addingTimeInterval(86_400), bootTime: 1))
        XCTAssertTrue(AddressSchedule.atLogin.isDue(last: start, lastBoot: 1, now: start.addingTimeInterval(60), bootTime: 500))
        XCTAssertFalse(AddressSchedule.every2Hours.isDue(last: start, lastBoot: 1, now: start.addingTimeInterval(7_000), bootTime: 1))
        XCTAssertTrue(AddressSchedule.every2Hours.isDue(last: start, lastBoot: 1, now: start.addingTimeInterval(7_200), bootTime: 1))
        XCTAssertTrue(AddressSchedule.every8Hours.isDue(last: start, lastBoot: 1, now: start.addingTimeInterval(60), bootTime: 500))
    }

    /// Choosing a schedule counts from then; once due, Wi-Fi gets a new address, only while
    /// it's turned on, and a canceled password waits for the next turn.
    func testScheduledChanges() async {
        let commands = FakeCommands()
        commands.set(.ifconfig, ["en0", "ether"], ether("8a:91:53:20:f6:8d"))
        commands.set(.networksetup, ["-getairportpower", "en0"], "Wi-Fi Power (en0): Off\n")
        let admin = FakeAdminRunner()
        let model = makeModel(commands: commands, admin: admin)
        model.bootTime = 1
        model.schedule = .every2Hours
        XCTAssertEqual(defaults.string(forKey: "network.schedule"), "every2Hours")
        let chosen = try! XCTUnwrap(model.lastScheduled)
        XCTAssertEqual(model.nextScheduled, chosen.addingTimeInterval(7_200))

        await model.changeIfDue(now: chosen.addingTimeInterval(60))
        XCTAssertTrue(admin.calls.isEmpty, "Not due yet")
        await model.changeIfDue(now: chosen.addingTimeInterval(7_200))
        XCTAssertTrue(admin.calls.isEmpty, "Wi-Fi is off")
        XCTAssertEqual(model.lastScheduled, chosen.addingTimeInterval(7_200), "Skipped until the next turn")

        commands.set(.networksetup, ["-getairportpower", "en0"], "Wi-Fi Power (en0): On\n")
        await model.changeIfDue(now: chosen.addingTimeInterval(7_300))
        XCTAssertTrue(admin.calls.isEmpty, "Counts from the last turn")
        await model.changeIfDue(now: chosen.addingTimeInterval(14_400))
        XCTAssertEqual(admin.calls.first?.steps, [[.macAddress(device: "en0", address: "5c:e9:1e:00:00:01", isWiFi: true)]])

        model.bootTime = 900
        model.schedule = .never
        await model.changeIfDue()
        XCTAssertEqual(admin.calls.count, 1, "Never is never, even after a restart")
    }

    /// The identity card reads what any app can: device-tree bytes become text, and this Mac
    /// has a serial number, a hardware UUID, and the user's names.
    func testReadsMacIdentity() async {
        XCTAssertEqual(MacIdentity.text(Data("Mac14,5\0".utf8)), "Mac14,5")
        XCTAssertEqual(MacIdentity.text("C02XYZ"), "C02XYZ")
        XCTAssertNil(MacIdentity.text(Data([0, 0])))
        XCTAssertNil(MacIdentity.text(42))

        let mac = MacIdentity.read()
        XCTAssertNotNil(mac.serialNumber)
        XCTAssertEqual(mac.hardwareUUID.flatMap(UUID.init(uuidString:)) != nil, true)
        XCTAssertNotNil(mac.modelIdentifier)
        XCTAssertEqual(mac.accountName, NSUserName())

        let model = makeModel(commands: FakeCommands(), admin: FakeAdminRunner(), isDryRun: true)
        await model.read()
        XCTAssertEqual(model.mac, mac)
    }
}
