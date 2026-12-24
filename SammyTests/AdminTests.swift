import XCTest
@testable import Sammy

final class AdminTests: XCTestCase {
    // MARK: The script

    func testCommandsUseFixedProgramsAndCheckedValues() {
        XCTAssertEqual(AdminCommand.firewall(true).arguments, [["/usr/libexec/ApplicationFirewall/socketfilterfw", "--setglobalstate", "on"]])
        XCTAssertEqual(AdminCommand.startupMute(false).arguments, [["/usr/sbin/nvram", "-d", "StartupMute"]])
        XCTAssertEqual(AdminCommand.wakeForNetwork(false).arguments, [["/usr/bin/pmset", "-a", "womp", "0"]])
        XCTAssertEqual(
            AdminCommand.systemDefault(path: "/Library/Preferences/com.apple.loginwindow", key: "GuestEnabled", value: .bool(false)).arguments,
            [["/usr/bin/defaults", "write", "/Library/Preferences/com.apple.loginwindow", "GuestEnabled", "-bool", "false"]]
        )
        XCTAssertEqual(
            AdminCommand.systemDefault(path: "/Library/Preferences/com.apple.loginwindow", key: "GuestEnabled", value: nil).arguments,
            [["/usr/bin/defaults", "delete", "/Library/Preferences/com.apple.loginwindow", "GuestEnabled"]]
        )
        XCTAssertEqual(AdminCommand.deleteApp(.pages).arguments, [["/bin/rm", "-rf", "/Applications/Pages.app"]])
    }

    /// Anything typed, like a computer name, stays one argument the shell can't read into.
    func testQuotingKeepsTypedTextInert() {
        let script = AdminScript.shell([[.computerName("Jane's Mac; rm -rf ~", localHostName: "Janes-Mac")]])
        XCTAssertTrue(script.contains("'ComputerName' 'Jane'\\''s Mac; rm -rf ~'"), script)
        XCTAssertTrue(script.hasPrefix("if '/usr/sbin/scutil'"))
        XCTAssertTrue(script.hasSuffix("then echo SAMMY_OK 0; else echo SAMMY_FAIL 0; fi"))
    }

    func testOneLinePerStepAndAppleScriptEscaping() {
        let script = AdminScript.shell([[.firewall(true)], [.stealthMode(true)]])
        XCTAssertEqual(script.split(separator: "\n").count, 2)
        let apple = AdminScript.appleScript(shell: "echo \"a\\b\"", prompt: "Change “Firewall”")
        XCTAssertEqual(apple, "do shell script \"echo \\\"a\\\\b\\\"\" with prompt \"Change “Firewall”\" with administrator privileges")
    }

    func testResultsAreReadPerStep() {
        XCTAssertEqual(AdminScript.results("SAMMY_OK 0\nSAMMY_FAIL 1\nSAMMY_OK 2\n", count: 3), [true, false, true])
        XCTAssertEqual(AdminScript.results("SAMMY_OK 0", count: 2), [true, false], "No answer counts as failed")
        XCTAssertEqual(AdminScript.results("SAMMY_OK 9", count: 1), [false])
    }

    func testLocalNetworkName() {
        XCTAssertEqual(AdminCommand.localHostName(from: "Jane's MacBook Pro"), "Janes-MacBook-Pro")
        XCTAssertEqual(AdminCommand.localHostName(from: "  Café — Mac  "), "Caf-Mac")
        XCTAssertEqual(AdminCommand.localHostName(from: "MacBook"), "MacBook")
    }

    // MARK: Plans

    private var preferences: FakePreferences!
    private var commands: FakeCommands!
    private var applier: SettingsApplier!

    override func setUp() {
        preferences = FakePreferences()
        commands = FakeCommands()
        applier = SettingsApplier(preferences: preferences, files: FakeFiles(), commands: commands)
    }

    private func setting(_ id: String) -> Setting { Catalog.setting(id)! }

    func testWhichSettingsNeedThePassword() {
        XCTAssertEqual(SettingsApplier.support(for: setting("dock.autohide")), .direct)
        XCTAssertEqual(SettingsApplier.support(for: setting("security.guestUser")), .admin)
        XCTAssertEqual(SettingsApplier.support(for: setting("security.firewall")), .admin)
        XCTAssertEqual(SettingsApplier.support(for: setting("appleApps.deleteGarageBand")), .admin)
        XCTAssertEqual(SettingsApplier.support(for: setting("network.dns")), .admin)
        XCTAssertEqual(SettingsApplier.support(for: setting("security.downloadWarning")), .direct, "Waits for a restart, but needs no password")
        XCTAssertEqual(SettingsApplier.support(for: setting("privacy.lockImmediately")), .later, "Needs the login password")
        for setting in Catalog.all where setting.needsAdmin {
            XCTAssertEqual(SettingsApplier.support(for: setting), .admin, setting.id)
        }
    }

    /// Undo holds the state that's about to be replaced.
    func testPlansRememberWhatTheyReplace() async throws {
        let guest = try await applier.adminPlan(for: setting("security.guestUser"), to: .bool(false))
        XCTAssertEqual(guest.commands, [.systemDefault(path: "/Library/Preferences/com.apple.loginwindow", key: "GuestEnabled", value: .bool(false))])
        XCTAssertEqual(guest.undo, [.systemDefault(path: "/Library/Preferences/com.apple.loginwindow", key: "GuestEnabled", value: nil)], "Unset before, so removed on undo")

        commands.set(.socketfilterfw, ["--getstealthmode"], "Firewall stealth mode is on")
        let stealth = try await applier.adminPlan(for: setting("security.stealthMode"), to: .bool(false))
        XCTAssertEqual(stealth.commands, [.stealthMode(false)])
        XCTAssertEqual(stealth.undo, [.stealthMode(true)])

        commands.set(.nvram, ["StartupMute"], status: 1, "data was not found")
        let chime = try await applier.adminPlan(for: setting("sound.startupChime"), to: .bool(false))
        XCTAssertEqual(chime.commands, [.startupMute(true)])
        XCTAssertEqual(chime.undo, [.startupMute(false)])
    }

    func testSecurityUpdatesSwitchAllThreeKeys() async throws {
        let file = "/Library/Preferences/com.apple.SoftwareUpdate"
        preferences[file, "CriticalUpdateInstall", .system] = .bool(true)
        let plan = try await applier.adminPlan(for: setting("security.autoSecurityUpdates"), to: .bool(true))
        XCTAssertEqual(plan.commands.count, 3)
        XCTAssertTrue(plan.undo.contains(.systemDefault(path: file, key: "CriticalUpdateInstall", value: .bool(true))))
        XCTAssertTrue(plan.undo.contains(.systemDefault(path: file, key: "ConfigDataInstall", value: nil)))
    }

    func testComputerNameKeepsTheOldOneAndChecksTheNew() async throws {
        commands.set(.scutil, ["--get", "ComputerName"], "Jane's MacBook Pro\n")
        commands.set(.scutil, ["--get", "LocalHostName"], "Janes-MacBook-Pro\n")
        let plan = try await applier.adminPlan(for: setting("network.computerName"), to: .string("MacBook"))
        XCTAssertEqual(plan.commands, [.computerName("MacBook", localHostName: "MacBook")])
        XCTAssertEqual(plan.undo, [.computerName("Jane's MacBook Pro", localHostName: "Janes-MacBook-Pro")])
        do {
            _ = try await applier.adminPlan(for: setting("network.computerName"), to: .string("   "))
            XCTFail("An empty name isn't allowed")
        } catch {
            XCTAssertEqual(error as? ApplyError, .invalidValue)
        }
    }

    /// The lock screen message is written as typed, removed when emptied (as System Settings
    /// does), and refused when it has line breaks or runs too long.
    func testLockScreenMessage() async throws {
        let file = "/Library/Preferences/com.apple.loginwindow"
        let message = setting("security.lockMessage")
        let set = try await applier.adminPlan(for: message, to: .string(" If found, write to finder@example.com "))
        XCTAssertEqual(set.commands, [.systemDefault(path: file, key: "LoginwindowText", value: .string("If found, write to finder@example.com"))])
        XCTAssertEqual(set.undo, [.systemDefault(path: file, key: "LoginwindowText", value: nil)])
        XCTAssertEqual(
            AdminCommand.systemDefault(path: file, key: "LoginwindowText", value: .string("It's mine")).arguments,
            [["/usr/bin/defaults", "write", file, "LoginwindowText", "-string", "It's mine"]]
        )

        preferences[file, "LoginwindowText", .system] = .string("Old message")
        let clear = try await applier.adminPlan(for: message, to: .string("   "))
        XCTAssertEqual(clear.commands, [.systemDefault(path: file, key: "LoginwindowText", value: nil)])
        XCTAssertEqual(clear.undo, [.systemDefault(path: file, key: "LoginwindowText", value: .string("Old message"))])

        for refused in ["Two\nlines", String(repeating: "a", count: 301)] {
            do {
                _ = try await applier.adminPlan(for: message, to: .string(refused))
                XCTFail("\(refused.prefix(10)) isn't allowed")
            } catch {
                XCTAssertEqual(error as? ApplyError, .invalidValue)
            }
        }
    }

    func testGatekeeperAndDNS() async throws {
        XCTAssertEqual(AdminCommand.gatekeeper(false).arguments, [["/usr/sbin/spctl", "--master-disable"]])
        XCTAssertEqual(AdminCommand.wifiDNS([]).arguments, [["/usr/sbin/networksetup", "-setdnsservers", "Wi-Fi", "Empty"]])
        XCTAssertEqual(AdminCommand.wifiDNS(["9.9.9.9", "2620:fe::fe"]).arguments, [["/usr/sbin/networksetup", "-setdnsservers", "Wi-Fi", "9.9.9.9", "2620:fe::fe"]])

        commands.set(.spctl, ["--status"], "assessments enabled")
        let gatekeeper = try await applier.adminPlan(for: setting("security.gatekeeper"), to: .bool(false))
        XCTAssertEqual(gatekeeper.commands, [.gatekeeper(false)])
        XCTAssertEqual(gatekeeper.undo, [.gatekeeper(true)])

        commands.set(.networksetup, ["-getdnsservers", "Wi-Fi"], "There aren't any DNS Servers set on Wi-Fi.")
        let dns = try await applier.adminPlan(for: setting("network.dns"), to: .strings(["1.1.1.1", "1.0.0.1"]))
        XCTAssertEqual(dns.commands, [.wifiDNS(["1.1.1.1", "1.0.0.1"])])
        XCTAssertEqual(dns.undo, [.wifiDNS([])], "Back to the router's")
        do {
            _ = try await applier.adminPlan(for: setting("network.dns"), to: .strings(["1.1.1.1; reboot"]))
            XCTFail("Only addresses are allowed")
        } catch {
            XCTAssertEqual(error as? ApplyError, .invalidValue)
        }
    }

    // MARK: Network and sharing

    func testSharingCommands() {
        XCTAssertEqual(AdminCommand.firewallBlockAll(true).arguments, [["/usr/libexec/ApplicationFirewall/socketfilterfw", "--setblockall", "on"]])
        XCTAssertEqual(AdminCommand.printerSharing(false).arguments, [["/usr/sbin/cupsctl", "--no-share-printers"]])
        XCTAssertEqual(AdminCommand.contentCaching(false).arguments, [["/usr/bin/AssetCacheManagerUtil", "deactivate"]])
        XCTAssertEqual(AdminCommand.sharingService(.screenSharing, false).arguments, [
            ["/bin/launchctl", "disable", "system/com.apple.screensharing"],
            ["/bin/launchctl", "bootout", "system/com.apple.screensharing"],
        ])
        XCTAssertEqual(AdminCommand.sharingService(.fileSharing, true).arguments.last, ["/bin/launchctl", "bootstrap", "system", "/System/Library/LaunchDaemons/com.apple.smbd.plist"])
    }

    /// Stopping a service that isn't running fails, which mustn't count as the change failing.
    func testAStepAllowedToFailDoesntStopTheRest() {
        let script = AdminScript.shell([[.sharingService(.screenSharing, false), .firewallBlockAll(true)]])
        XCTAssertTrue(script.contains("{ '/bin/launchctl' 'bootout' 'system/com.apple.screensharing' >/dev/null 2>&1 || true; } && '/usr/libexec/ApplicationFirewall/socketfilterfw'"), script)
    }

    /// The output macOS 27 really printed for each.
    func testReadingNetworkAndSharingState() {
        XCTAssertEqual(SettingsReader.blocksAllIncoming(CommandOutput(status: 0, text: "Firewall has block all state set to disabled.")), false)
        XCTAssertEqual(SettingsReader.blocksAllIncoming(CommandOutput(status: 0, text: "Firewall has block all state set to enabled.")), true)
        XCTAssertEqual(SettingsReader.isLoaded(CommandOutput(status: 113, text: "Could not find service")), false)
        XCTAssertEqual(SettingsReader.isLoaded(CommandOutput(status: 0, text: "system/com.apple.smbd = { … }")), true)
        XCTAssertNil(SettingsReader.isLoaded(CommandOutput(status: 1, text: "")), "Anything else is unknown, not off")
        XCTAssertEqual(SettingsReader.sharesPrinters(CommandOutput(status: 0, text: "_debug_logging=0\n_share_printers=0\n_user_cancel_any=0")), false)
        XCTAssertEqual(SettingsReader.cachesContent(CommandOutput(status: 0, text: "Content caching is deactivated: (no error)")), false)
        XCTAssertEqual(SettingsReader.cachesContent(CommandOutput(status: 0, text: "Content caching is activated")), true)
    }

    func testSharingPlansUndoToWhatWasThere() async throws {
        commands.set(.launchctl, ["print", "system/com.apple.screensharing"], status: 0, "system/com.apple.screensharing = {")
        let screen = try await applier.adminPlan(for: setting("sharing.screenSharing"), to: .bool(false))
        XCTAssertEqual(screen.commands, [.sharingService(.screenSharing, false)])
        XCTAssertEqual(screen.undo, [.sharingService(.screenSharing, true)], "It was running, so undo starts it again")

        commands.set(.cupsctl, [], "_share_printers=1")
        let printers = try await applier.adminPlan(for: setting("sharing.printerSharing"), to: .bool(false))
        XCTAssertEqual(printers.undo, [.printerSharing(true)])

        let timeZone = try await applier.adminPlan(for: setting("privacy.autoTimeZone"), to: .bool(false))
        XCTAssertEqual(timeZone.commands, [.systemDefault(path: "/Library/Preferences/com.apple.timezone.auto", key: "Active", value: .bool(false))])
        XCTAssertEqual(timeZone.undo, [.systemDefault(path: "/Library/Preferences/com.apple.timezone.auto", key: "Active", value: nil)])
    }

    /// Power settings, with the `pmset -g` output this Mac really prints.
    func testPowerSettings() async throws {
        XCTAssertEqual(AdminCommand.power(.powerNap, false).arguments, [["/usr/bin/pmset", "-a", "powernap", "0"]])
        let output = CommandOutput(status: 0, text: "System-wide power settings:\nCurrently in use:\n standby              1\n powernap             1\n networkoversleep     0\n tcpkeepalive         0\n womp                 0")
        XCTAssertEqual(SettingsReader.powerSwitch("powernap", in: output), true)
        XCTAssertEqual(SettingsReader.powerSwitch("tcpkeepalive", in: output), false)
        XCTAssertNil(SettingsReader.powerSwitch("destroyfvkeyonstandby", in: output), "Not on this Mac")
        XCTAssertEqual(SettingsReader.powerSwitch(.destroyFVKeyOnStandby, in: output), false, "Left out while it's off")
        XCTAssertNil(SettingsReader.powerSwitch(.powerNap, in: CommandOutput(status: 0, text: "")), "Others stay unknown")
        XCTAssertEqual(SettingsReader.powerSwitch(.destroyFVKeyOnStandby, in: CommandOutput(status: 0, text: " DestroyFVKeyOnStandby 1")), true)
        XCTAssertEqual(AdminCommand.power(.destroyFVKeyOnStandby, true).arguments, [["/usr/bin/pmset", "-a", "destroyfvkeyonstandby", "1"]])
        XCTAssertEqual(SettingsReader.powerSwitch("standby", in: output), true, "Not confused with standbydelay or the like")

        commands.set(.pmset, ["-g"], output.text)
        let nap = try await applier.adminPlan(for: setting("privacy.powerNap"), to: .bool(false))
        XCTAssertEqual(nap.commands, [.power(.powerNap, false)])
        XCTAssertEqual(nap.undo, [.power(.powerNap, true)])
    }

    func testLoginWindowSettings() async throws {
        XCTAssertEqual(AdminCommand.disableAutoLogin.arguments, [
            ["/usr/bin/defaults", "delete", "/Library/Preferences/com.apple.loginwindow", "autoLoginUser"],
            ["/bin/rm", "-f", "/etc/kcpassword"],
        ])
        XCTAssertTrue(AdminScript.shell([[.disableAutoLogin]]).hasPrefix("if { '/usr/bin/defaults' 'delete'"), "Already gone is fine")
        let autoLogin = try await applier.adminPlan(for: setting("security.autoLogin"), to: nil)
        XCTAssertTrue(autoLogin.undo.isEmpty, "The stored password can't be brought back")

        // Deleting what's already gone is done, not failed.
        XCTAssertEqual(AdminCommand.systemDefault(path: "/Library/Preferences/x", key: "k", value: nil).invocations.map(\.mayFail), [true])
        XCTAssertEqual(AdminCommand.systemDefault(path: "/Library/Preferences/x", key: "k", value: .bool(true)).invocations.map(\.mayFail), [false])
        XCTAssertEqual(AdminCommand.startupMute(false).invocations.map(\.mayFail), [true])

        let hints = try await applier.adminPlan(for: setting("security.passwordHints"), to: .int(0))
        XCTAssertEqual(hints.commands, [.systemDefault(path: "/Library/Preferences/com.apple.loginwindow", key: "RetriesUntilHint", value: .int(0))])
        XCTAssertEqual(hints.undo, [.systemDefault(path: "/Library/Preferences/com.apple.loginwindow", key: "RetriesUntilHint", value: nil)])
    }

    func testTypedDNSAddresses() {
        XCTAssertEqual(AdminCommand.dnsAddresses(from: "9.9.9.9 149.112.112.112"), ["9.9.9.9", "149.112.112.112"])
        XCTAssertEqual(AdminCommand.dnsAddresses(from: "1.1.1.1, 2606:4700:4700::1111"), ["1.1.1.1", "2606:4700:4700::1111"])
        XCTAssertNil(AdminCommand.dnsAddresses(from: "dns.quad9.net"))
        XCTAssertNil(AdminCommand.dnsAddresses(from: "300.1.1.1"))
    }

    func testDeletingAnAppHasNoUndo() async throws {
        let plan = try await applier.adminPlan(for: setting("appleApps.deleteGarageBand"), to: nil)
        XCTAssertEqual(plan.commands, [.deleteApp(.garageBand)])
        XCTAssertTrue(plan.undo.isEmpty)
    }

    func testMovingToTheTrashNeverOverwrites() {
        let script = AdminScript.shell([[.moveToTrash(path: "/Library/Caches/it's", destination: "/Users/x/.Trash/it's", user: 501)]])
        XCTAssertEqual(script, "if '/bin/test' '!' '-e' '/Users/x/.Trash/it'\\''s' >/dev/null 2>&1 && '/bin/mv' '-n' '/Library/Caches/it'\\''s' '/Users/x/.Trash/it'\\''s' >/dev/null 2>&1 && { '/usr/sbin/chown' '-R' '501' '/Users/x/.Trash/it'\\''s' >/dev/null 2>&1 || true; }; then echo SAMMY_OK 0; else echo SAMMY_FAIL 0; fi")
    }
}
