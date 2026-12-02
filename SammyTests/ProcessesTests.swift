import Foundation
import XCTest
@testable import Sammy

/// Processes: reading the kernel's list, nettop's numbers, the rules, and the model's math.
@MainActor
final class ProcessesTests: XCTestCase {
    func testReadsEveryProcessIncludingThisOne() {
        let samples = ProcessList.read()
        XCTAssertGreaterThan(samples.count, 20)
        let me = samples.first { $0.pid == getpid() }
        XCTAssertNotNil(me?.cpuTime)
        XCTAssertGreaterThan(me?.memory ?? 0, 1_000_000)
        XCTAssertEqual(me?.uid, getuid())
        // launchd is root's, so only its short form can be read: no CPU or memory.
        let launchd = samples.first { $0.pid == 1 }
        XCTAssertEqual(launchd?.uid, 0)
        XCTAssertNil(launchd?.cpuTime)
    }

    func testReadsNettop() {
        let totals = ProcessList.network(fromNettop: """
        ,bytes_in,bytes_out,
        apsd.590,1399768,8075284,
        com.apple.WebKit.Networking.4110,10,20,
        broken line
        """)
        XCTAssertEqual(totals[590]?.received, 1_399_768)
        XCTAssertEqual(totals[4110]?.sent, 20)
        XCTAssertEqual(totals.count, 2)
    }

    func testJudgesRunningPrograms() {
        let exists: (String) -> Bool = { _ in true }
        XCTAssertEqual(ProcessesModel.rules(path: "/usr/bin/true", signer: CodeSigner(isApple: true), notarized: nil, exists: { _ in false }), [])
        XCTAssertEqual(ProcessesModel.rules(path: "/Applications/A.app/Contents/MacOS/A", signer: CodeSigner(developer: "A", teamID: "T"), notarized: true, exists: exists), [])
        XCTAssertEqual(ProcessesModel.rules(path: "/Applications/A.app/Contents/MacOS/A", signer: CodeSigner(developer: "A", teamID: "T"), notarized: false, exists: exists), [.notNotarized])
        XCTAssertEqual(ProcessesModel.rules(path: "/Users/Shared/.x/agent", signer: CodeSigner(), notarized: nil, exists: { _ in false }),
                       [.deletedProgram, .notSigned, .hiddenPlace])
        XCTAssertEqual(ProcessesModel.rules(path: "/opt/tool", signer: CodeSigner(isAdHoc: true), notarized: nil, exists: exists), [.adHoc])
    }

    func testWorksOutCPUNetworkAndFilters() async {
        let commands = FakeCommands()
        let me = getuid()
        let rounds: [[ProcessList.Sample]] = [
            [ProcessList.Sample(pid: 100, parent: 1, uid: me, name: "Busy", path: "/Applications/Busy.app/Contents/MacOS/Busy", cpuTime: 0, memory: 10),
             ProcessList.Sample(pid: 200, parent: 1, uid: 0, name: "rootd", path: "/usr/libexec/rootd"),
             ProcessList.Sample(pid: 300, parent: 100, uid: me, name: "helper", path: "/tmp/.x/helper", cpuTime: 0)],
            [ProcessList.Sample(pid: 100, parent: 1, uid: me, name: "Busy", path: "/Applications/Busy.app/Contents/MacOS/Busy", cpuTime: 2_000_000_000, memory: 10),
             ProcessList.Sample(pid: 200, parent: 1, uid: 0, name: "rootd", path: "/usr/libexec/rootd"),
             ProcessList.Sample(pid: 300, parent: 100, uid: me, name: "helper", path: "/tmp/.x/helper", cpuTime: 0)],
        ]
        let box = SampleBox(rounds)
        let model = ProcessesModel(commands: commands, isDryRun: true, read: { box.next() }, judge: { path in
            path.hasPrefix("/usr/") ? nil : path.hasPrefix("/tmp/") ? (CodeSigner(), nil) : (CodeSigner(developer: "Busy Co", teamID: "B"), true)
        }, exists: { !$0.hasPrefix("/tmp/") })
        commands.set(.nettop, ["-P", "-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"], "Busy.100,1000,500,\n")
        await model.sample()
        try? await Task.sleep(for: .milliseconds(500))
        commands.set(.nettop, ["-P", "-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"], "Busy.100,6000,500,\n")
        await model.sample()

        let busy = model.processes.first { $0.pid == 100 }
        // Two seconds of CPU in about half a second: hundreds of percent, as on several cores.
        XCTAssertGreaterThan(busy?.cpu ?? 0, 150)
        XCTAssertGreaterThan(busy?.receiving ?? 0, 1_000)
        XCTAssertEqual(busy?.sending, 0)
        XCTAssertEqual(busy?.signer.developer, "Busy Co")
        let root = model.processes.first { $0.pid == 200 }
        XCTAssertNil(root?.cpu)
        XCTAssertNil(root?.receiving)
        XCTAssertEqual(root?.rules, [])
        XCTAssertEqual(root?.user, "root")
        XCTAssertFalse(model.wasJudged(root!))
        let helper = model.processes.first { $0.pid == 300 }
        XCTAssertEqual(helper?.parentName, "Busy")
        XCTAssertEqual(helper?.rules, [.deletedProgram, .notSigned, .hiddenPlace])

        model.filter = .flagged
        XCTAssertEqual(model.shown.map(\.pid), [300])
        model.filter = .mine
        XCTAssertEqual(Set(model.shown.map(\.pid)), [100, 300])
        model.filter = .all
        model.search = "busy"
        XCTAssertEqual(model.shown.map(\.pid), [100])
        model.search = "200"
        XCTAssertEqual(model.shown.map(\.pid), [200])

        XCTAssertFalse(model.canQuit(root!))
        XCTAssertTrue(model.canQuit(busy!))
        // A dry run only writes it down.
        model.quit(busy!, force: true)
        XCTAssertNil(model.errorMessage)
    }
}

/// Hands out one round of samples per read, then repeats the last.
private final class SampleBox: @unchecked Sendable {
    private var rounds: [[ProcessList.Sample]]
    private let lock = NSLock()

    init(_ rounds: [[ProcessList.Sample]]) {
        self.rounds = rounds
    }

    func next() -> [ProcessList.Sample] {
        lock.withLock { rounds.count > 1 ? rounds.removeFirst() : rounds[0] }
    }
}
