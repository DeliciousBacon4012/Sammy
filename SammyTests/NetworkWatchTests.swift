import Foundation
import XCTest
@testable import Sammy

/// Network Watch: nettop's connection lines, which addresses are on the internet, and the
/// model's sampling, naming, saving, and pruning.
@MainActor
final class NetworkWatchTests: XCTestCase {
    func testReadsNettopConnections() {
        let connections = NetworkTraffic.connections(fromNettop: """
        ,bytes_in,bytes_out,
        apsd.590,2229256,4332523,
        tcp4 192.168.4.38:62929<->17.57.144.43:5223,2229256,4332523,
        airportd.687,0,0,
        udp4 *:*<->*:*,,,
        Discord Helper.4100,10,20,
        tcp6 2601:1::5.50123<->2606:4700::6810:84e5.443,1000,200,
        tcp6 fe80::1%lo0.49152<->fe80::1%lo0.1234,1,1,
        """)
        XCTAssertEqual(connections.count, 3)
        XCTAssertEqual(connections[0].pid, 590)
        XCTAssertEqual(connections[0].address, "17.57.144.43")
        XCTAssertEqual(connections[0].port, 5223)
        XCTAssertEqual(connections[0].received, 2_229_256)
        XCTAssertEqual(connections[1].process, "Discord Helper")
        XCTAssertEqual(connections[1].address, "2606:4700::6810:84e5")
        XCTAssertEqual(connections[1].port, 443)
        XCTAssertEqual(connections[2].address, "fe80::1")
    }

    func testKnowsInternetAddresses() {
        for address in ["17.57.144.43", "8.8.8.8", "2606:4700::6810:84e5", "::ffff:8.8.8.8"] {
            XCTAssertTrue(NetworkTraffic.isInternet(address), address)
        }
        for address in ["192.168.4.38", "10.0.0.1", "172.20.1.1", "127.0.0.1", "169.254.1.1", "224.0.0.251", "100.64.0.1",
                        "::1", "fe80::1", "fd00::1", "ff02::fb", "::ffff:192.168.1.1", "*", "nonsense"] {
            XCTAssertFalse(NetworkTraffic.isInternet(address), address)
        }
        XCTAssertEqual(NetworkTraffic.owner(ofProgram: "/Applications/Chat.app/Contents/Frameworks/Chat Helper.app/Contents/MacOS/Chat Helper"), "/Applications/Chat.app")
        XCTAssertEqual(NetworkTraffic.owner(ofProgram: "/opt/tool"), "/opt/tool")
        XCTAssertEqual(NetworkTraffic.owner(ofProgram: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app/Contents/MacOS/Safari"), "/Applications/Safari.app")
        XCTAssertEqual(NetworkWatchModel.siteName("ec2-3-3-3-3.compute-1.amazonaws.com"), "Amazon Web Services (amazonaws.com)")
        XCTAssertEqual(NetworkWatchModel.siteName("lb-140-82-112-21-iad.github.com"), "github.com")
    }

    func testRecordsWhatAppsSentAndNamesTheServers() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NetworkWatch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: folder.appendingPathComponent("defaults").path))
        let file = folder.appendingPathComponent("history.json")
        let commands = FakeCommands()
        let programs: [pid_t: String] = [100: "/Applications/Chat.app/Contents/Frameworks/Chat Helper.app/Contents/MacOS/Chat Helper",
                                         200: "/usr/libexec/apsd", 300: "/opt/tool"]
        func model(now: @escaping () -> Date = Date.init) -> NetworkWatchModel {
            NetworkWatchModel(commands: commands, file: file, defaults: defaults, isApple: { $0.hasPrefix("/usr/") },
                              program: { programs[$0] },
                              lookUp: { $0 == "3.3.3.3" ? "ec2-3-3-3-3.compute-1.amazonaws.com" : nil },
                              resolve: { $0 == "api.mixpanel.com" ? ["1.1.1.1"] : [] }, now: now)
        }
        func nettop(chat: UInt64, other: UInt64, apsd: UInt64) -> String {
            """
            Chat Helper.100,0,0,
            tcp4 192.168.1.2:5000<->1.1.1.1:443,\(chat),\(chat / 2),
            tcp4 192.168.1.2:5001<->3.3.3.3:443,\(other),0,
            tcp4 192.168.1.2:5002<->192.168.1.9:80,999,999,
            apsd.200,0,0,
            tcp4 192.168.1.2:5003<->17.1.1.1:5223,\(apsd),0,

            """
        }
        let watch = model()
        commands.set(.nettop, NetworkTraffic.arguments, nettop(chat: 1_000, other: 500, apsd: 50))
        await watch.load()
        await watch.sample()
        // The first sample only notes where each connection stands.
        XCTAssertTrue(watch.records.isEmpty)

        commands.set(.nettop, NetworkTraffic.arguments, nettop(chat: 4_000, other: 700, apsd: 80) + "tool.300,0,0,\ntcp4 192.168.1.2:6000<->9.9.9.9:443,10,10,\n")
        await watch.sample()
        // The local network and Apple's apsd are left out; the helper counts as its app; the
        // tool's new connection counts in full.
        XCTAssertEqual(Set(watch.records.map(\.program)), ["/Applications/Chat.app", "/opt/tool"])
        let mixpanel = watch.records.first { $0.address == "1.1.1.1" }
        XCTAssertEqual(mixpanel?.received, 3_000)
        XCTAssertEqual(mixpanel?.sent, 1_500)
        XCTAssertEqual(watch.records.first { $0.address == "3.3.3.3" }?.name, "ec2-3-3-3-3.compute-1.amazonaws.com")
        XCTAssertEqual(watch.records.first { $0.address == "9.9.9.9" }?.received, 10)

        let talks = await watch.talks(for: URL(fileURLWithPath: "/Applications/Chat.app"), codeHosts: ["api.mixpanel.com", "example.org"])
        XCTAssertEqual(talks.map(\.name), ["api.mixpanel.com", "Amazon Web Services (amazonaws.com)"])
        XCTAssertEqual(talks.map(\.isTracking), [true, false])
        XCTAssertEqual(talks.first?.total, 4_500)

        // Saved and read back; a week and a half later it's gone.
        watch.saveBeforeQuitting()
        let again = model()
        await again.load()
        XCTAssertEqual(again.records, watch.records)
        let later = model(now: { Date().addingTimeInterval(10 * 86_400) })
        await later.load()
        XCTAssertTrue(later.records.isEmpty)

        watch.clear()
        XCTAssertTrue(watch.records.isEmpty)
    }
}
