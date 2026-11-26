import XCTest
@testable import Sammy

@MainActor
final class StartupItemsTests: XCTestCase {
    /// Shaped like `sfltool dumpbtm` on macOS 27, with made-up apps.
    private let dump = """
    ========================
     Records for UID -2 : FFFFEEEE-DDDD-CCCC-BBBB-AAAAFFFFFFFE
    ========================

     ServiceManagement migrated: true
     Items:

     #1:
                     UUID: 11111111-0000-0000-0000-000000000001
                     Name: com.example.helperd
           Developer Name: Example Tools, Inc.
          Team Identifier: EXAMPLE123
                     Type: legacy daemon (0x10010)
                    Flags: [ legacy ] (0x1)
              Disposition: [enabled, allowed, notified] (0xb)
               Identifier: 16.com.example.helperd
                      URL: /Library/LaunchDaemons/com.example.helperd.plist
          Executable Path: /Library/PrivilegedHelperTools/com.example.helperd
               Generation: 2

    ========================
     Records for UID 501 : F224AACF-0000-0000-0000-000000000000
    ========================

     ServiceManagement migrated: true
     Items:

     #1:
                     UUID: 22222222-0000-0000-0000-000000000001
                     Name: Notes Plus
           Developer Name: Notes Plus LLC
          Team Identifier: NOTES12345
                     Type: app (0x2)
                    Flags: [  ] (0)
              Disposition: [enabled, allowed, notified] (0xb)
               Identifier: 2.com.notesplus.app
                      URL: /Applications/Notes Plus.app
        Embedded Item Identifiers:
            #1: 4.com.notesplus.launcher
     #2:
                     UUID: 22222222-0000-0000-0000-000000000002
                     Name: Notes Plus Launcher
           Developer Name: Notes Plus LLC
          Team Identifier: NOTES12345
                     Type: login item (0x4)
                    Flags: [  ] (0)
              Disposition: [disabled, disallowed, notified] (0x8)
               Identifier: 4.com.notesplus.launcher
                      URL: Contents/Library/LoginItems/Launcher.app
        Parent Identifier: 2.com.notesplus.app
     #3:
                     UUID: 22222222-0000-0000-0000-000000000003
                     Name: updater.plist
           Developer Name: (null)
                     Type: legacy agent (0x10008)
                    Flags: [ legacy ] (0x1)
              Disposition: [enabled, allowed, not notified] (0x3)
               Identifier: 8.com.unknown.updater
                      URL: /Users/501/Library/LaunchAgents/com.unknown.updater.plist
          Executable Path: /Users/501/.local/updater
     #4:
                     UUID: 22222222-0000-0000-0000-000000000004
                     Name: Notes Plus Preview
                     Type: quicklook (0x800)
               Identifier: 2048.com.notesplus.preview

    ========================
     Records for UID 502 : 00000000-0000-0000-0000-000000000000
    ========================
     #1:
                     Name: Someone Else's Agent
                     Type: agent (0x8)
               Identifier: 8.com.other.agent
    """

    func testParsesStartupItems() {
        let items = StartupItemsReader.parse(dump, uid: 501, home: "/Users/test")
        XCTAssertEqual(items.map(\.name), ["com.example.helperd", "Notes Plus Launcher", "updater.plist"], "Apps, plug-ins, and other users' items are left out")

        let daemon = items[0]
        XCTAssertEqual(daemon.kind, .daemon)
        XCTAssertTrue(daemon.isLegacy)
        XCTAssertTrue(daemon.isSystemWide)
        XCTAssertTrue(daemon.isEnabled)
        XCTAssertEqual(daemon.developer, "Example Tools, Inc.")
        XCTAssertEqual(daemon.executablePath, "/Library/PrivilegedHelperTools/com.example.helperd")
        XCTAssertEqual(daemon.url?.path, "/Library/LaunchDaemons/com.example.helperd.plist")
        XCTAssertEqual(daemon.displayName, "com.example.helperd", "No app to name it by")

        let login = items[1]
        XCTAssertEqual(login.kind, .loginItem)
        XCTAssertFalse(login.isLegacy)
        XCTAssertFalse(login.isEnabled)
        XCTAssertFalse(login.isAllowed, "\"disallowed\" isn't \"allowed\"")
        XCTAssertEqual(login.parentName, "Notes Plus")
        XCTAssertEqual(login.url?.path, "/Applications/Notes Plus.app/Contents/Library/LoginItems/Launcher.app", "Inside the parent app")
        XCTAssertEqual(login.appURL?.path, "/Applications/Notes Plus.app")
        XCTAssertTrue(login.isOff)

        let agent = items[2]
        XCTAssertEqual(agent.kind, .agent)
        XCTAssertNil(agent.developer, "(null) means no known developer")
        XCTAssertFalse(agent.isSigned)
        XCTAssertFalse(agent.isSystemWide)
        XCTAssertEqual(agent.url?.path, "/Users/test/Library/LaunchAgents/com.unknown.updater.plist", "The list's /Users/<uid> is the home folder")
        XCTAssertEqual(agent.executablePath, "/Users/test/.local/updater")
        XCTAssertNil(agent.appURL)
        XCTAssertFalse(agent.isApple)
    }

    /// Apple's items have no developer in the list but are Apple's; a label takes its app's name.
    func testAppleItemsAndLabels() {
        let apple = """
         Records for UID 501 : F224AACF-0000-0000-0000-000000000000
         #1:
                         Name: Passwords
                         Type: app (0x2)
                   Identifier: 2.com.apple.Passwords
                          URL: /System/Applications/Passwords.app
         #2:
                         Name: PasswordsMenuBarExtra
               Developer Name: (null)
                         Type: login item (0x4)
                  Disposition: [enabled, allowed, notified] (0xb)
                   Identifier: 4.com.apple.Passwords.MenuBarExtra
                          URL: Contents/Library/LoginItems/PasswordsMenuBarExtra.app
            Parent Identifier: 2.com.apple.Passwords
         #3:
                         Name: Guard
              Team Identifier: GUARD12345
                         Type: app (0x2)
                   Identifier: 2.com.guard.app
                          URL: /Applications/Guard.app
         #4:
                         Name: com.guard.daemon
               Developer Name: Guard Software
                         Type: legacy daemon (0x10010)
                  Disposition: [enabled, allowed, notified] (0xb)
                   Identifier: 16.com.guard.daemon
                          URL: /Library/LaunchDaemons/com.guard.daemon.plist
            Parent Identifier: 2.com.guard.app
        """
        let items = StartupItemsReader.parse(apple, uid: 501, home: "/Users/test")
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items[0].isApple)
        XCTAssertTrue(items[0].isSigned)
        XCTAssertEqual(items[1].displayName, "Guard")
        XCTAssertFalse(items[1].isApple)
    }

    /// Two reads at once share one, and the list comes out by kind.
    func testModelGroupsByKind() async {
        let commands = FakeCommands()
        commands.set(.sfltool, ["dumpbtm"], dump)
        let model = StartupItemsModel(reader: StartupItemsReader(commands: commands, uid: 501), switcher: StartupSwitch(commands: commands, admin: FakeAdminRunner(), uid: 501, isDryRun: true))
        async let first: Void = model.read()
        async let second: Void = model.read()
        _ = await (first, second)
        XCTAssertTrue(model.hasRead)
        XCTAssertFalse(model.failed)
        XCTAssertEqual(model.sections.map(\.kind), [.loginItem, .agent, .daemon])
        XCTAssertEqual(model.unsigned.map(\.name), ["updater.plist"])
    }

    /// launchd's own off switch is read without a password and shows on the item.
    func testReadsWhatLaunchdKeepsOff() async {
        XCTAssertEqual(StartupItemsReader.disabledLabels(in: """
            \tdisabled services = {
            \t\t"com.example.helperd" => disabled
            \t\t"com.example.on" => enabled
            \t\t"com.example.old" => true
            \t}
            """), ["com.example.helperd", "com.example.old"])

        let commands = FakeCommands()
        commands.set(.sfltool, ["dumpbtm"], dump)
        commands.set(.launchctl, ["print-disabled", "system"], "\"com.example.helperd\" => disabled")
        commands.set(.launchctl, ["print-disabled", "gui/501"], "\"com.example.helperd\" => enabled")
        let items = await StartupItemsReader(commands: commands, uid: 501).read() ?? []
        let daemon = try? XCTUnwrap(items.first { $0.kind == .daemon })
        XCTAssertEqual(daemon?.label, "com.example.helperd")
        XCTAssertEqual(daemon?.isDisabledByLaunchd, true, "Daemons are looked up in the system list")
        XCTAssertEqual(daemon?.isOff, true)
        XCTAssertEqual(daemon?.canSwitch, true)
        XCTAssertEqual(items.first { $0.kind == .agent }?.canSwitch, true)
        XCTAssertEqual(items.first { $0.kind == .loginItem }?.canSwitch, false, "Login Items settings switches login items")
    }

    /// Agents switch without a password; daemons go through the administrator batch.
    func testSwitchesAgentsAndDaemons() async throws {
        let items = StartupItemsReader.parse(dump, uid: 501, home: "/Users/test")
        let daemon = try XCTUnwrap(items.first { $0.kind == .daemon })
        let agent = try XCTUnwrap(items.first { $0.kind == .agent })
        let login = try XCTUnwrap(items.first { $0.kind == .loginItem })
        let commands = FakeCommands()
        commands.set(.launchctl, ["disable", "gui/501/com.unknown.updater"], "")
        let admin = FakeAdminRunner()
        let switcher = StartupSwitch(commands: commands, admin: admin, uid: 501, isDryRun: false)

        try await switcher.set(agent, on: false)
        XCTAssertEqual(commands.runs, [["disable", "gui/501/com.unknown.updater"], ["bootout", "gui/501/com.unknown.updater"]])
        try await switcher.set(daemon, on: false)
        XCTAssertEqual(admin.calls.first?.steps, [[.launchDaemon(label: "com.example.helperd", plist: "/Library/LaunchDaemons/com.example.helperd.plist", on: false)]])
        do {
            try await switcher.set(login, on: false)
            XCTFail("A login item isn't Sammy's to switch")
        } catch {
            XCTAssertEqual(error as? StartupSwitchError, .unsupported)
        }
        // launchctl refusing is a failure.
        do {
            try await switcher.set(agent, on: true)
            XCTFail("enable had no answer")
        } catch {
            XCTAssertEqual(error as? StartupSwitchError, .failed)
        }

        // A dry run runs nothing.
        let quiet = FakeCommands()
        try await StartupSwitch(commands: quiet, admin: FakeAdminRunner(), uid: 501, isDryRun: true).set(agent, on: false)
        XCTAssertTrue(quiet.runs.isEmpty)
    }

    /// The daemon step's script, and labels checked before anything runs.
    func testDaemonStepAndLabels() {
        let off = AdminScript.shell([[.launchDaemon(label: "com.example.helperd", plist: "/Library/LaunchDaemons/com.example.helperd.plist", on: false)]])
        XCTAssertTrue(off.contains("'/bin/launchctl' 'disable' 'system/com.example.helperd' >/dev/null 2>&1 && { '/bin/launchctl' 'bootout' 'system/com.example.helperd' >/dev/null 2>&1 || true; }"))
        let on = AdminScript.shell([[.launchDaemon(label: "com.example.helperd", plist: "/Library/LaunchDaemons/com.example.helperd.plist", on: true)]])
        XCTAssertTrue(on.contains("'enable' 'system/com.example.helperd'"))
        XCTAssertTrue(on.contains("'bootstrap' 'system' '/Library/LaunchDaemons/com.example.helperd.plist'"))
        XCTAssertTrue(AdminCommand.isLaunchLabel("org.wireshark.ChmodBPF"))
        XCTAssertTrue(AdminCommand.isLaunchLabel("io.OpenMouse.OpenMouse-Bridge"))
        for bad in ["", "a b", "../x", "x;rm", "-x", "naïve"] {
            XCTAssertFalse(AdminCommand.isLaunchLabel(bad), bad)
        }
    }

    /// Turning off asks nothing more of the model; a dry run shows the change until the next read,
    /// a closed password dialog changes nothing, and a failure says so.
    func testModelTurnsOff() async throws {
        let commands = FakeCommands()
        commands.set(.sfltool, ["dumpbtm"], dump)
        let admin = FakeAdminRunner()
        let dryRun = StartupItemsModel(reader: StartupItemsReader(commands: commands, uid: 501), switcher: StartupSwitch(commands: commands, admin: admin, uid: 501, isDryRun: true))
        await dryRun.read()
        let agent = try XCTUnwrap(dryRun.items.first { $0.kind == .agent })
        await dryRun.set(agent, on: false)
        XCTAssertEqual(dryRun.items.first { $0.kind == .agent }?.isOff, true)
        XCTAssertTrue(dryRun.changing.isEmpty)
        XCTAssertNil(dryRun.errorMessage)

        admin.answer = .canceled
        let live = StartupItemsModel(reader: StartupItemsReader(commands: commands, uid: 501), switcher: StartupSwitch(commands: commands, admin: admin, uid: 501, isDryRun: false))
        await live.read()
        let daemon = try XCTUnwrap(live.items.first { $0.kind == .daemon })
        await live.set(daemon, on: false)
        XCTAssertNil(live.errorMessage, "Closing the password dialog isn't an error")
        admin.answer = .results([false])
        await live.set(daemon, on: false)
        XCTAssertEqual(live.errorMessage, "com.example.helperd couldn't be turned off.")
    }

    func testReadsThroughSfltool() async {
        let commands = FakeCommands()
        commands.set(.sfltool, ["dumpbtm"], dump)
        let items = await StartupItemsReader(commands: commands, uid: 501).read()
        XCTAssertEqual(items?.count, 3)
        let unreadable = await StartupItemsReader(commands: FakeCommands(), uid: 501).read()
        XCTAssertNil(unreadable)
    }
}
