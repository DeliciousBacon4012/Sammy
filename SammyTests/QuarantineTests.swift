import Foundation
import XCTest
@testable import Sammy

/// Quarantine on made-up apps, launch agents, and daemons in a temporary folder. A real process
/// (a copy of /bin/sleep inside the made-up app) checks that it's stopped.
@MainActor
final class QuarantineTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var agents: URL!
    private var daemons: URL!
    private var store: URL!

    override func setUp() async throws {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("QuarantineTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        // Spelled the way macOS lists it (/private/var), as the model sees it.
        root = URL(fileURLWithPath: VolumeWalker.realPath(made.path), isDirectory: true)
        home = root.appendingPathComponent("home")
        agents = home.appendingPathComponent("Library/LaunchAgents")
        daemons = root.appendingPathComponent("System-wide/LaunchDaemons")
        store = root.appendingPathComponent("Quarantine")
        for folder in [agents!, daemons!, root.appendingPathComponent("Apps")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeApp(_ name: String) throws -> (app: URL, program: URL) {
        let app = root.appendingPathComponent("Apps/\(name).app")
        let program = app.appendingPathComponent("Contents/MacOS/\(name)")
        try FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: program)
        return (app, program)
    }

    private func model(admin: FakeAdminRunner = FakeAdminRunner(), commands: FakeCommands = FakeCommands(), isDryRun: Bool = false,
                       canMove: @escaping @Sendable (URL) -> Bool = { _ in true }) -> QuarantineModel {
        QuarantineModel(folder: store, admin: admin, commands: commands, isDryRun: isDryRun, home: home,
                        launchFolders: [agents, daemons], canMove: canMove)
    }

    /// The whole app goes, its running program is stopped, its launch agent is booted out and
    /// moved with it; Put Back returns both and starts the agent again; the list is kept.
    func testQuarantinesTheWholeAppAndPutsItBack() async throws {
        let (app, program) = try makeApp("Helper")
        let agent = agents.appendingPathComponent("com.example.helper.plist")
        try (["Label": "com.example.helper", "ProgramArguments": [program.path, "300"]] as NSDictionary).write(to: agent)
        let process = try Process.run(program, arguments: ["300"])
        let commands = FakeCommands()
        let quarantine = model(commands: commands)

        let worked = await quarantine.quarantine(program, reason: "XProtect: TEST")
        XCTAssertTrue(worked)
        process.waitUntilExit()
        XCTAssertFalse(process.isRunning)
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: agent.path))
        let item = try XCTUnwrap(quarantine.items.first)
        XCTAssertEqual(item.name, "Helper.app")
        XCTAssertEqual(item.reason, "XProtect: TEST")
        XCTAssertEqual(item.jobs.map(\.label), ["com.example.helper"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.stored))
        XCTAssertFalse(item.stored.hasSuffix(".app"), "Stored under a name macOS can't open")
        XCTAssertTrue(commands.runs.contains(["bootout", "gui/\(getuid())", agent.path]))
        XCTAssertEqual(model().items, quarantine.items, "Kept between launches")

        await quarantine.restore(item)
        XCTAssertNil(quarantine.errorMessage)
        XCTAssertTrue(FileManager.default.fileExists(atPath: program.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: agent.path))
        XCTAssertTrue(commands.runs.contains(["bootstrap", "gui/\(getuid())", agent.path]))
        XCTAssertTrue(quarantine.items.isEmpty)
    }

    func testDeletesForGoodAndRefusesMacOSAndFolders() async throws {
        let (app, _) = try makeApp("Gone")
        let quarantine = model()
        await quarantine.quarantine(app, reason: "Not signed")
        let item = try XCTUnwrap(quarantine.items.first)
        quarantine.delete(item)
        XCTAssertTrue(quarantine.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.stored))

        XCTAssertNil(quarantine.item(for: URL(fileURLWithPath: "/System/Applications/Calculator.app/Contents/MacOS/Calculator")))
        XCTAssertNil(quarantine.item(for: URL(fileURLWithPath: "/usr/bin/curl")))
        XCTAssertNil(quarantine.item(for: home.appendingPathComponent("Library/LaunchAgents")))
        XCTAssertNil(quarantine.item(for: URL(fileURLWithPath: "/Applications")))
        XCTAssertNil(quarantine.item(for: Bundle.main.bundleURL), "Never Sammy itself, or what holds it")
        XCTAssertEqual(quarantine.item(for: URL(fileURLWithPath: "/Applications/Bad.app/Contents/Resources/x.zip"))?.path, "/Applications/Bad.app")
        let worked = await quarantine.quarantine(URL(fileURLWithPath: "/usr/bin/curl"), reason: "")
        XCTAssertFalse(worked)
        XCTAssertNotNil(quarantine.errorMessage)
    }

    /// Things the user can't move, and daemons, go in one password; a canceled password leaves
    /// everything where it was.
    func testDaemonsAndProtectedFilesTakeOnePassword() async throws {
        let (app, program) = try makeApp("Daemon")
        let daemon = daemons.appendingPathComponent("com.example.daemon.plist")
        try (["Label": "com.example.daemon", "Program": program.path] as NSDictionary).write(to: daemon)
        let admin = FakeAdminRunner()
        admin.answer = .canceled
        let quarantine = model(admin: admin) { $0.path.contains("System-wide") == false && $0.lastPathComponent != "Daemon.app" ? true : false }

        var worked = await quarantine.quarantine(app, reason: "Not signed")
        XCTAssertFalse(worked)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
        XCTAssertTrue(quarantine.items.isEmpty)
        let steps = try XCTUnwrap(admin.calls.first?.steps.first)
        XCTAssertEqual(steps.first, .launchDaemon(label: "com.example.daemon", plist: daemon.path, on: false))
        XCTAssertEqual(steps.count, 3, "Stop the daemon, then move the app and its plist")

        admin.answer = .worked
        admin.onRun = { steps in
            for case .quarantine(let path, let destination, _) in steps.flatMap(\.self) {
                try? FileManager.default.moveItem(atPath: path, toPath: destination)
            }
        }
        worked = await quarantine.quarantine(app, reason: "Not signed")
        XCTAssertTrue(worked)
        XCTAssertEqual(admin.calls.count, 2)
        XCTAssertEqual(quarantine.items.first?.byAdmin, true)
        XCTAssertEqual(quarantine.items.first?.jobs.first?.isDaemon, true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: daemon.path))
    }

    /// A canceled password after the launch agent already moved puts the agent back, and starts
    /// it again, rather than deleting it with the empty box.
    func testACanceledPasswordPutsMovedLaunchAgentsBack() async throws {
        let (app, program) = try makeApp("Mixed")
        let agent = agents.appendingPathComponent("com.example.mixed.plist")
        try (["Label": "com.example.mixed", "Program": program.path] as NSDictionary).write(to: agent)
        let admin = FakeAdminRunner()
        admin.answer = .canceled
        let commands = FakeCommands()
        let quarantine = model(admin: admin, commands: commands) { $0.pathExtension != "app" }

        let worked = await quarantine.quarantine(app, reason: "Not signed")
        XCTAssertFalse(worked)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: agent.path), "The agent is the user's file, and comes back")
        XCTAssertEqual(commands.runs.last, ["bootstrap", "gui/\(getuid())", agent.path])
        XCTAssertTrue(quarantine.items.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.path).filter { !$0.hasSuffix(".json") }, [], "No empty box stays")
    }

    /// An app that moved while its daemon's password was canceled is in quarantine, and said to be.
    func testAnAppWithoutItsDaemonIsStillQuarantined() async throws {
        let (app, program) = try makeApp("Half")
        let daemon = daemons.appendingPathComponent("com.example.half.plist")
        try (["Label": "com.example.half", "Program": program.path] as NSDictionary).write(to: daemon)
        let admin = FakeAdminRunner()
        admin.answer = .canceled
        let quarantine = model(admin: admin) { !$0.path.contains("System-wide") }

        let worked = await quarantine.quarantine(app, reason: "Not signed")
        XCTAssertTrue(worked)
        XCTAssertEqual(quarantine.items.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.path))
        let message = try XCTUnwrap(quarantine.errorMessage)
        XCTAssertFalse(message.contains("wasn't quarantined"), message)
    }

    /// A canceled password while putting back leaves everything in quarantine, so trying again works.
    func testPuttingBackCanBeTriedAgainAfterACanceledPassword() async throws {
        let (app, program) = try makeApp("Again")
        let daemon = daemons.appendingPathComponent("com.example.again.plist")
        try (["Label": "com.example.again", "Program": program.path] as NSDictionary).write(to: daemon)
        let admin = FakeAdminRunner()
        admin.onRun = { steps in
            for step in steps.flatMap(\.self) {
                switch step {
                case .quarantine(let from, let to, _), .putBack(let from, let to, _, _): try? FileManager.default.moveItem(atPath: from, toPath: to)
                default: break
                }
            }
        }
        let quarantine = model(admin: admin) { !$0.path.contains("System-wide") }
        await quarantine.quarantine(app, reason: "Not signed")
        let item = try XCTUnwrap(quarantine.items.first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: daemon.path))

        let working = admin.onRun
        admin.answer = .canceled
        admin.onRun = { _ in }
        await quarantine.restore(item)
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.path), "Still in quarantine, as the message says")
        XCTAssertEqual(quarantine.items, [item])

        admin.answer = .worked
        admin.onRun = working
        quarantine.errorMessage = nil
        await quarantine.restore(item)
        XCTAssertNil(quarantine.errorMessage)
        XCTAssertTrue(FileManager.default.fileExists(atPath: program.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: daemon.path))
        XCTAssertTrue(quarantine.items.isEmpty)
    }

    /// A job that runs a script inside the item through /bin/sh starts it too.
    func testFindsJobsThatRunItThroughAShell() throws {
        let (app, _) = try makeApp("Scripted")
        let script = app.appendingPathComponent("Contents/Resources/run.sh")
        let agent = agents.appendingPathComponent("com.example.scripted.plist")
        try (["Label": "com.example.scripted", "ProgramArguments": ["/bin/sh", script.path]] as NSDictionary).write(to: agent)
        try (["Label": "com.example.other", "ProgramArguments": ["/bin/sh", "-c", "true"]] as NSDictionary).write(to: agents.appendingPathComponent("com.example.other.plist"))
        XCTAssertEqual(Quarantine.jobs(starting: app, in: [agents]).map(\.label), ["com.example.scripted"])
        XCTAssertEqual(MalwarePlaces.launchPrograms(in: [agents]).map(\.path), [], "The script isn't there yet")
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh".utf8).write(to: script)
        XCTAssertEqual(MalwarePlaces.launchPrograms(in: [agents]).map(\.path), [script.path], "A scan checks the script, not the shell")
    }

    func testADryRunOnlyWritesItDown() async throws {
        let (app, program) = try makeApp("Kept")
        let quarantine = model(isDryRun: true)
        await quarantine.quarantine(program, reason: "XProtect: TEST")
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
        XCTAssertEqual(quarantine.items.first?.isDryRun, true)
        await quarantine.restore(try XCTUnwrap(quarantine.items.first))
        XCTAssertTrue(quarantine.items.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
    }
}
