import XCTest
@testable import Sammy

/// The suspicious finder's fixed rules, over made-up startup items and settings.
final class SuspicionTests: XCTestCase {
    private let dump = """
    ========================
     Records for UID 501 : F224AACF-0000-0000-0000-000000000000
    ========================

     ServiceManagement migrated: true
     Items:

     #1:
                     UUID: 22222222-0000-0000-0000-000000000001
                     Name: com.example.updater
           Developer Name: (null)
          Team Identifier: (null)
                     Type: legacy agent (0x10008)
                    Flags: [ legacy ] (0x1)
              Disposition: [enabled, allowed, notified] (0xb)
               Identifier: 8.com.example.updater
                      URL: /Users/501/Library/LaunchAgents/com.example.updater.plist
          Executable Path: /Users/501/.cache/updater.sh
               Generation: 1
     #2:
                     UUID: 22222222-0000-0000-0000-000000000002
                     Name: Notes Plus
           Developer Name: Notes Plus LLC
          Team Identifier: NOTES12345
                     Type: login item (0x4)
                    Flags: [  ] (0)
              Disposition: [enabled, allowed, notified] (0xb)
               Identifier: 4.com.notesplus.app
                      URL: /Applications/Notes Plus.app
               Generation: 1
     #3:
                     UUID: 22222222-0000-0000-0000-000000000003
                     Name: Clean Helper
           Developer Name: Clean Co
          Team Identifier: CLEAN12345
                     Type: login item (0x4)
                    Flags: [  ] (0)
              Disposition: [enabled, allowed, notified] (0xb)
               Identifier: 4.com.clean.helper
                      URL: /Applications/Clean Helper.app
               Generation: 1
    """

    func testPlacesAndScripts() {
        XCTAssertTrue(SuspicionRules.isHiddenOrTemporary("/Users/me/.cache/run"))
        XCTAssertTrue(SuspicionRules.isHiddenOrTemporary("/private/tmp/x"))
        XCTAssertTrue(SuspicionRules.isHiddenOrTemporary("/Users/Shared/agent"))
        XCTAssertFalse(SuspicionRules.isHiddenOrTemporary("/Applications/Notes.app/Contents/MacOS/Notes"))
        XCTAssertFalse(SuspicionRules.isHiddenOrTemporary("/Users/me/.hidden-file"), "Only folders count")
        XCTAssertTrue(SuspicionRules.isScript(path: "/bin/bash", start: Data()))
        XCTAssertTrue(SuspicionRules.isScript(path: "/opt/run", start: Data("#!".utf8)))
        XCTAssertFalse(SuspicionRules.isScript(path: "/opt/run", start: Data([0xcf, 0xfa])))
    }

    /// An unsigned script in a dot folder breaks four rules; a notarized app none; a
    /// signed app Apple never notarized breaks one; Apple's own are never findings.
    func testStartupItems() async throws {
        let commands = FakeCommands()
        commands.set(.sfltool, ["dumpbtm"], dump)
        var finder = SuspiciousFinder(startup: StartupItemsReader(commands: commands, uid: 501), commands: commands)
        finder.signer = { url in url.path.hasSuffix(".app") ? CodeSigner(developer: "Someone", teamID: "TEAM") : CodeSigner() }
        finder.notarization = { $0.path.contains("Clean Helper") }
        finder.fileStart = { $0.hasSuffix(".sh") ? Data("#!".utf8) : Data() }
        let read = await finder.startupFindings()
        let found = try XCTUnwrap(read)
        XCTAssertEqual(found.map(\.name), ["com.example.updater", "Notes Plus"])
        guard found.count == 2 else { return }
        XCTAssertEqual(found[0].rules, [.notSigned, .hiddenPlace, .script])
        XCTAssertTrue(found[0].isSerious)
        XCTAssertEqual(found[1].rules, [.notNotarized])
        XCTAssertFalse(found[1].isSerious)

        let parsed = StartupItemsReader.parse(dump, uid: 501, home: "/Users/me")
        guard parsed.count == 3 else { return XCTFail("\(parsed.count) items") }
        let apple = parsed[1]
        XCTAssertEqual(SuspicionRules.check(apple, program: CodeSigner(isApple: true), notarized: false, isScript: true, parentTeam: "X", now: .now), [])
        var recent = parsed[2]
        recent.appeared = Date(timeIntervalSinceNow: -3_600)
        XCTAssertEqual(SuspicionRules.check(recent, program: nil, notarized: true, isScript: false, parentTeam: "OTHER", now: .now), [.signerMismatch, .recentlyAdded])
    }

    /// Extensions from Firefox- and Chromium-family profiles: the browser's own parts and
    /// themes are left out; ones that skipped the store or came this week are findings.
    func testBrowserExtensions() async throws {
        let support = FileManager.default.temporaryDirectory.appendingPathComponent("support-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: support) }
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let old = now.addingTimeInterval(-90 * 86_400), recent = now.addingTimeInterval(-86_400)
        func write(_ object: Any, _ path: String) throws {
            let url = support.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: object).write(to: url)
        }
        try write(["addons": [
            ["type": "extension", "location": "app-profile", "id": "ublock@example", "defaultLocale": ["name": "uBlock"], "signedState": 2, "installDate": old.timeIntervalSince1970 * 1000],
            ["type": "extension", "location": "app-profile", "id": "sideload@example", "defaultLocale": ["name": "Coupons"], "signedState": 0, "installDate": recent.timeIntervalSince1970 * 1000],
            ["type": "theme", "location": "app-builtin", "id": "dark@mozilla.org", "defaultLocale": ["name": "Dark"]],
        ]], "MullvadBrowser/Profiles/abc.default/extensions.json")
        func chromeTime(_ date: Date) -> String { String(Int64((date.timeIntervalSince1970 + 11_644_473_600) * 1_000_000)) }
        try write(["extensions": ["settings": [
            "aaaa": ["from_webstore": true, "location": 1, "manifest": ["name": "Password Manager"], "install_time": chromeTime(old)],
            "bbbb": ["from_webstore": false, "location": 4, "install_time": chromeTime(old)],
            "cccc": ["location": 5, "manifest": ["name": "Chrome PDF Viewer"]],
        ]]], "Google/Chrome/Default/Preferences")
        try write(["name": "__MSG_appName__", "default_locale": "en"], "Google/Chrome/Default/Extensions/bbbb/1.0_0/manifest.json")
        try write(["appName": ["message": "Page Helper"]], "Google/Chrome/Default/Extensions/bbbb/1.0_0/_locales/en/messages.json")

        let read = BrowserExtensionReader(support: support).read().sorted { $0.name < $1.name }
        XCTAssertEqual(read.map(\.name), ["Coupons", "Page Helper", "Password Manager", "uBlock"])
        XCTAssertEqual(read.map(\.browser), ["Mullvad Browser", "Chrome", "Chrome", "Mullvad Browser"])
        XCTAssertEqual(read.map(\.isFromStore), [false, false, true, true])
        XCTAssertEqual(read[2].installed?.timeIntervalSince1970 ?? 0, old.timeIntervalSince1970, accuracy: 1)

        let commands = FakeCommands()
        var finder = SuspiciousFinder(startup: StartupItemsReader(commands: commands, uid: 501), commands: commands)
        finder.extensions = BrowserExtensionReader(support: support)
        let found = await finder.extensionFindings(now: now).sorted { $0.name < $1.name }
        XCTAssertEqual(found.map(\.name), ["Coupons", "Page Helper"])
        XCTAssertEqual(found.map(\.rules), [[.outsideStore, .recentlyAdded], [.outsideStore]])
    }

    /// Apps nobody signed, and signed apps Apple never notarized.
    func testApps() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apps-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["Unsigned", "Signed", "Notarized"] {
            let contents = root.appendingPathComponent("\(name).app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.\(name)", "CFBundleName": name], format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        }
        let commands = FakeCommands()
        var finder = SuspiciousFinder(startup: StartupItemsReader(commands: commands, uid: 501), commands: commands)
        finder.signer = { $0.lastPathComponent == "Unsigned.app" ? CodeSigner() : CodeSigner(developer: "Example", teamID: "EXAMPLE") }
        finder.notarization = { $0.lastPathComponent == "Notarized.app" }
        let found = await finder.appFindings(roots: [root]).sorted { $0.name < $1.name }
        // The test folder is a temporary one, which is a rule of its own.
        XCTAssertEqual(found.map(\.name), ["Notarized", "Signed", "Unsigned"])
        XCTAssertEqual(found.map(\.rules), [[.hiddenPlace], [.notNotarized, .hiddenPlace], [.notSigned, .hiddenPlace]])
        XCTAssertEqual(found[1].developer, "Example")
    }

    func testSettings() async throws {
        let commands = FakeCommands()
        commands.set(.profiles, ["status", "-type", "enrollment"], "Enrolled via DEP: No\nMDM enrollment: Yes (User Approved)\n")
        commands.set(.profiles, ["show", "-type", "configuration"], """
        me[1] attribute: name: ManagedSettings User Settings
        me[1] attribute: organization: (null)
        me[1] attribute: installationDate: 2026-11-16 05:30:46 +0000
        me[1] attribute: profileIdentifier: com.apple.ManagedSettings.macOS.7BE2
        me[2] attribute: name: Free VPN
        me[2] attribute: organization: Totally Safe Ltd
        me[2] attribute: installationDate: 2026-11-25 10:00:00 +0000
        me[2] attribute: profileIdentifier: com.example.vpn
        There are 2 user configuration profiles installed for 'me'
        """)
        commands.set(.scutil, ["--proxy"], """
        <dictionary> {
          HTTPEnable : 1
          HTTPPort : 8080
          HTTPProxy : proxy.example.com
          HTTPSEnable : 0
          ProxyAutoConfigEnable : 1
          ProxyAutoConfigURLString : http://wpad/wpad.dat
        }
        """)
        let hosts = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString)")
        try "127.0.0.1\tlocalhost\n255.255.255.255\tbroadcasthost\n::1             localhost\n# 1.2.3.4 old\n0.0.0.0 ads.example.com # blocked\n".write(to: hosts, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: hosts) }
        var finder = SuspiciousFinder(startup: StartupItemsReader(commands: commands, uid: 501), commands: commands)
        finder.hostsURL = hosts
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-26T12:00:00Z"))
        let found = await finder.settingFindings(now: now)
        XCTAssertEqual(found.map(\.id), ["managed", "profile com.example.vpn", "proxy", "hosts"], "Screen Time's profile isn't one")
        XCTAssertEqual(found[1].rules, [.profile, .recentlyAdded])
        XCTAssertEqual(found[1].detail, "Totally Safe Ltd")
        XCTAssertEqual(found[2].detail, "HTTP proxy.example.com:8080, Automatic http://wpad/wpad.dat")
        XCTAssertEqual(found[3].detail, "0.0.0.0 ads.example.com")

        let quiet = FakeCommands()
        quiet.set(.profiles, ["status", "-type", "enrollment"], "Enrolled via DEP: No\nMDM enrollment: No\n")
        var clean = SuspiciousFinder(startup: StartupItemsReader(commands: quiet, uid: 501), commands: quiet)
        clean.hostsURL = URL(fileURLWithPath: "/nonexistent")
        let none = await clean.settingFindings(now: now)
        XCTAssertTrue(none.isEmpty)
    }
}
