import XCTest
@testable import Sammy

/// Maintenance with fakes: nothing runs for real and no password is asked.
@MainActor
final class MaintenanceTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        // A suite named by a file path keeps test defaults out of ~/Library/Preferences.
        suite = FileManager.default.temporaryDirectory.appendingPathComponent("SammyMaintenance-\(UUID().uuidString)").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testAdminTasksShareOnePasswordAndOthersRunAsTheUser() async throws {
        let admin = FakeAdminRunner()
        let commands = FakeCommands()
        commands.set(.diskutil, ["verifyVolume", "/"], "Started file system verification\nThe volume /dev/rdisk3s1 appears to be OK\nFinished")
        commands.set(.lsregister, ["-kill", "-r", "-domain", "local", "-domain", "system", "-domain", "user"], "")
        let model = MaintenanceModel(admin: admin, commands: commands, defaults: defaults, isDryRun: false)

        await model.run([.flushDNS, .freeMemory, .verifyDisk, .rebuildLaunchServices])
        XCTAssertEqual(admin.calls.count, 1, "One password for every admin task")
        XCTAssertEqual(admin.calls.first?.steps, [[.maintenance(.flushDNS)], [.maintenance(.freeMemory)]])
        XCTAssertEqual(commands.runs.count, 2)
        XCTAssertEqual(model.outcomes[.verifyDisk], .init(worked: true, text: "No problems found."))
        XCTAssertEqual(model.outcomes[.flushDNS]?.worked, true)
        XCTAssertFalse(model.isRunning)
        XCTAssertNotNil(model.lastRun[.verifyDisk])

        // Remembered for the next launch.
        let again = MaintenanceModel(admin: admin, commands: commands, defaults: defaults, isDryRun: false)
        XCTAssertEqual(Set(again.lastRun.keys), [.flushDNS, .freeMemory, .verifyDisk, .rebuildLaunchServices])
    }

    func testCanceledPasswordAndProblemsAreSaid() async throws {
        let admin = FakeAdminRunner()
        admin.answer = .canceled
        let commands = FakeCommands()
        commands.set(.diskutil, ["verifyVolume", "/"], status: 1, "Checking volume\nThe volume was found to be corrupt and needs to be repaired")
        let model = MaintenanceModel(admin: admin, commands: commands, defaults: defaults, isDryRun: false)

        await model.run([.reindexSpotlight, .verifyDisk])
        XCTAssertEqual(model.outcomes[.reindexSpotlight], .init(worked: false, text: "The administrator password wasn't entered."))
        XCTAssertEqual(model.outcomes[.verifyDisk]?.worked, false)
        XCTAssertEqual(model.outcomes[.verifyDisk]?.text, "The volume was found to be corrupt and needs to be repaired")
        XCTAssertTrue(model.lastRun.isEmpty, "Only what worked is remembered")
    }

    func testADryRunRunsNothingButLogsTheAdminSteps() async throws {
        let commands = FakeCommands()
        let model = MaintenanceModel(admin: DryRunAdminRunner(), commands: commands, defaults: defaults, isDryRun: true)
        await model.run([.thinSnapshots, .rebuildLaunchServices])
        XCTAssertTrue(commands.runs.isEmpty)
        XCTAssertEqual(model.outcomes[.rebuildLaunchServices]?.worked, false)
        XCTAssertEqual(model.outcomes[.thinSnapshots]?.worked, true)
    }

    func testEachTaskRunsMacOSsOwnTools() {
        XCTAssertEqual(AdminCommand.maintenance(.flushDNS).arguments, [["/usr/bin/dscacheutil", "-flushcache"], ["/usr/bin/killall", "-HUP", "mDNSResponder"]])
        XCTAssertEqual(AdminCommand.maintenance(.reindexSpotlight).arguments, [["/usr/bin/mdutil", "-E", "/"]])
        XCTAssertEqual(AdminCommand.maintenance(.freeMemory).arguments, [["/usr/sbin/purge"]])
        XCTAssertEqual(AdminCommand.maintenance(.thinSnapshots).arguments.first?.prefix(3), ["/usr/bin/tmutil", "thinlocalsnapshots", "/"])
        XCTAssertEqual(MaintenanceTask.allCases.filter(\.needsAdmin), [.flushDNS, .reindexSpotlight, .thinSnapshots, .freeMemory])
        for task in MaintenanceTask.allCases {
            for step in task.arguments {
                XCTAssertTrue(FileManager.default.isExecutableFile(atPath: step[0]), "\(step[0]) is on this Mac")
            }
        }
    }
}
