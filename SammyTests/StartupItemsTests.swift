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
        let model = StartupItemsModel(reader: StartupItemsReader(commands: commands, uid: 501))
        async let first: Void = model.read()
        async let second: Void = model.read()
        _ = await (first, second)
        XCTAssertTrue(model.hasRead)
        XCTAssertFalse(model.failed)
        XCTAssertEqual(model.sections.map(\.kind), [.loginItem, .agent, .daemon])
        XCTAssertEqual(model.unsigned.map(\.name), ["updater.plist"])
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
