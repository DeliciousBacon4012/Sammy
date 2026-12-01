import XCTest
@testable import Sammy

@MainActor
final class ListeningAppsTests: XCTestCase {
    private let netstat = """
        Active Internet connections (including servers)
        Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)          rxbytes      txbytes  rhiwat  shiwat          process:pid    state  options
        tcp4       0      0  127.0.0.1.63023        *.*                    LISTEN                 0            0  131072  131072           claude:45466  00100 00000006
        tcp6       0      0  *.61980                *.*                    LISTEN                 0            0  131072  131072         rapportd:671    00100 00000006
        tcp4       0      0  *.5000                 *.*                    LISTEN                 0            0  131072  131072  Google Chrome H:812    00100 00000006
        tcp4       0      0  192.168.1.20.52344     17.57.146.10.443       ESTABLISHED      12345        678  131072  131072           Safari:900    00100 00000006
        tcp6       0      0  ::1.631                *.*                    LISTEN                 0            0  131072  131072            cupsd:120    00100 00000006
        """

    /// Only waiting sockets count, a name with spaces still gives its pid, and loopback is local.
    func testReadsListeningSockets() async {
        let sockets = ListeningAppsReader.sockets(fromNetstat: netstat)
        XCTAssertEqual(sockets.map(\.pid), [45466, 671, 812, 120])
        XCTAssertEqual(sockets.map(\.port), [63023, 61980, 5000, 631])
        XCTAssertEqual(sockets.map(\.isLocalOnly), [true, false, false, true])
        let lsof = "p631\nf9\nn*:7000\nf10\nn*:7000\np120\nf5\nn[::1]:631\nf6\nn127.0.0.1:631\n"
        let owned = ListeningAppsReader.sockets(fromLsof: lsof)
        XCTAssertEqual(owned.map(\.pid), [631, 631, 120, 120])
        XCTAssertEqual(owned.map(\.address), ["*", "*", "::1", "127.0.0.1"])
        XCTAssertEqual(owned.map(\.isLocalOnly), [false, false, true, true])
        XCTAssertEqual(CodeSigner.developerName(fromCertificate: "Developer ID Application: Jane Doe (ABCDE12345)"), "Jane Doe")
        XCTAssertEqual(CodeSigner.developerName(fromCertificate: "Software Signing"), "Software Signing")

        // This Mac: netstat runs without a password, and Apple's own programs read as Apple.
        let apps = await ListeningAppsReader(commands: ProcessRunner()).read()
        // A Mac always has something listening (rapportd, for Handoff), and lsof sees it from an
        // ad-hoc signed app, where netstat shows no network sockets.
        XCTAssertFalse(apps?.isEmpty ?? true)
        XCTAssertTrue(CodeSigner.read(URL(fileURLWithPath: "/usr/sbin/netstat")).isApple)
    }
}
