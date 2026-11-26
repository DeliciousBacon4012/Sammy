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
                      URL: file:///Library/LaunchDaemons/com.example.helperd.plist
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
                      URL: file:///Applications/Notes%20Plus.app/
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
                      URL: file:///Applications/Notes%20Plus.app/Contents/Library/LoginItems/Launcher.app/
        Parent Identifier: 2.com.notesplus.app
     #3:
                     UUID: 22222222-0000-0000-0000-000000000003
                     Name: updater.plist
           Developer Name: (null)
                     Type: legacy agent (0x10008)
                    Flags: [ legacy ] (0x1)
              Disposition: [enabled, allowed, not notified] (0x3)
               Identifier: 8.com.unknown.updater
                      URL: file:///Users/test/Library/LaunchAgents/com.unknown.updater.plist
          Executable Path: /Users/test/.local/updater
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
        let items = StartupItemsReader.parse(dump, uid: 501)
        XCTAssertEqual(items.map(\.name), ["com.example.helperd", "Notes Plus Launcher", "updater.plist"], "Apps, plug-ins, and other users' items are left out")

        let daemon = items[0]
        XCTAssertEqual(daemon.kind, .daemon)
        XCTAssertTrue(daemon.isLegacy)
        XCTAssertTrue(daemon.isSystemWide)
        XCTAssertTrue(daemon.isEnabled)
        XCTAssertEqual(daemon.developer, "Example Tools, Inc.")
        XCTAssertEqual(daemon.executablePath, "/Library/PrivilegedHelperTools/com.example.helperd")
        XCTAssertEqual(daemon.url?.path, "/Library/LaunchDaemons/com.example.helperd.plist")

        let login = items[1]
        XCTAssertEqual(login.kind, .loginItem)
        XCTAssertFalse(login.isLegacy)
        XCTAssertFalse(login.isEnabled)
        XCTAssertFalse(login.isAllowed, "\"disallowed\" isn't \"allowed\"")
        XCTAssertEqual(login.parentName, "Notes Plus")
        XCTAssertEqual(login.url?.path, "/Applications/Notes Plus.app/Contents/Library/LoginItems/Launcher.app")

        let agent = items[2]
        XCTAssertEqual(agent.kind, .agent)
        XCTAssertNil(agent.developer, "(null) means no known developer")
        XCTAssertFalse(agent.isSigned)
        XCTAssertFalse(agent.isSystemWide)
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
