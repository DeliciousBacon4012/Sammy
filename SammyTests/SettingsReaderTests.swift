import XCTest
@testable import Sammy

final class SettingsReaderTests: XCTestCase {
    private var preferences: FakePreferences!
    private var commands: FakeCommands!
    private var files: FakeFiles!
    private var reader: SettingsReader!

    override func setUp() {
        preferences = FakePreferences()
        commands = FakeCommands()
        files = FakeFiles()
        reader = SettingsReader(preferences: preferences, commands: commands, files: files, hasFullDiskAccess: true)
    }

    private func read(_ id: String) async -> Reading {
        await reader.reading(of: Catalog.setting(id)!)
    }

    // MARK: Preferences

    /// A key nobody wrote reads as macOS's own value, marked as unchanged.
    func testUnsetKeyShowsMacDefault() async {
        let reading = await read("dock.showRecents")
        XCTAssertEqual(reading, .value(.bool(true), isDefault: true))
    }

    func testStoredValueIsMarkedChanged() async {
        preferences["com.apple.dock", "show-recents"] = .bool(false)
        let reading = await read("dock.showRecents")
        XCTAssertEqual(reading, .value(.bool(false), isDefault: false))
    }

    /// Written down, but the same as macOS's own value: not a change.
    func testStoredDefaultIsNotAChange() async {
        preferences["/Library/Preferences/com.apple.loginwindow", "SHOWFULLNAME", .system] = .bool(false)
        let reading = await read("security.loginNameAndPassword")
        XCTAssertEqual(reading, .value(.bool(false), isDefault: true))
    }

    /// `defaults write -int 1` for a switch still reads as on.
    func testSwitchStoredAsNumberReadsAsOnOrOff() async {
        preferences["com.apple.dock", "autohide"] = .int(1)
        let reading = await read("dock.autohide")
        XCTAssertEqual(reading, .value(.bool(true), isDefault: false))
    }

    /// "Look Up suggestions" is stored as LookupSuggestionsDisabled, so true means off.
    func testInvertedSwitchReadsTheRightWay() async {
        preferences["com.apple.lookup.shared", "LookupSuggestionsDisabled"] = .bool(true)
        let reading = await read("privacy.lookUpSuggestions")
        XCTAssertEqual(reading, .value(.bool(true), isDefault: false))
        XCTAssertEqual(Catalog.setting("privacy.lookUpSuggestions")?.isOn(.bool(true)), false)
    }

    /// A delay written as a whole number still reads as seconds; a size written as a decimal
    /// still reads as points.
    func testNumbersTakeTheControlsForm() async {
        preferences["com.apple.dock", "autohide-delay"] = .int(0)
        preferences["com.apple.dock", "tilesize"] = .double(47.6)
        preferences["com.apple.dock", "autohide-time-modifier"] = .double(Double(Float(0.15)))
        let animation = await read("dock.autohideAnimation")
        XCTAssertEqual(animation, .value(.double(0.15), isDefault: false))
        let delay = await read("dock.autohideDelay")
        let size = await read("dock.iconSize")
        XCTAssertEqual(delay, .value(.double(0), isDefault: false))
        XCTAssertEqual(size, .value(.int(48), isDefault: true), "48 is macOS's own size")
    }

    func testGlobalAndHostKeysAreSeparate() async {
        preferences[PreferenceKey.globalDomain, "AppleShowAllExtensions"] = .bool(true)
        preferences["com.apple.Spotlight", "MenuItemHidden", .currentHost] = .int(1)
        let extensions = await read("finder.showExtensions")
        let spotlight = await read("menuBar.spotlightIcon")
        XCTAssertEqual(extensions, .value(.bool(true), isDefault: false))
        XCTAssertEqual(spotlight, .value(.int(1), isDefault: false))
        XCTAssertEqual(Catalog.setting("menuBar.spotlightIcon")?.isOn(.int(1)), false, "Spotlight's icon is hidden")
    }

    /// Without Full Disk Access, Safari's settings look unset; they must read as unknown instead.
    func testSafariWithoutFullDiskAccessIsUnknown() async {
        reader.hasFullDiskAccess = false
        let address = await read("safari.fullAddress")
        let develop = await read("safari.developMenu")
        XCTAssertEqual(address, .unknown(.needsFullDiskAccess))
        XCTAssertEqual(develop, .unknown(.needsFullDiskAccess))
    }

    func testSystemFilesAreReadForAdminSettings() async {
        preferences["/Library/Preferences/com.apple.loginwindow", "GuestEnabled", .system] = .bool(true)
        let reading = await read("security.guestUser")
        XCTAssertEqual(reading, .value(.bool(true), isDefault: false))
    }

    // MARK: Recipes

    func testHotCornersAreOffOnlyWhenAllFourAre() async {
        for corner in ["tl", "tr", "bl"] { preferences["com.apple.dock", "wvous-\(corner)-corner"] = .int(1) }
        let quickNoteStillThere = await read("windows.hotCornersOff")
        XCTAssertEqual(quickNoteStillThere, .action(done: false))
        preferences["com.apple.dock", "wvous-br-corner"] = .int(1)
        let allOff = await read("windows.hotCornersOff")
        XCTAssertEqual(allOff, .action(done: true))
    }

    func testEmptyDockReadsAsDone() async {
        let neverTouched = await read("dock.clearApps")
        XCTAssertEqual(neverTouched, .action(done: false))
        preferences.counts[PreferenceKey(domain: "com.apple.dock", key: "persistent-apps", scope: .user)] = 0
        let emptied = await read("dock.clearApps")
        XCTAssertEqual(emptied, .action(done: true))
    }

    func testClockDetailsNeedEverySwitch() async {
        let clock = "com.apple.menuextra.clock"
        for key in ["Show24Hour", "ShowSeconds", "ShowDayOfWeek"] { preferences[clock, key] = .bool(true) }
        let missingDate = await read("menuBar.clockDetails")
        XCTAssertEqual(missingDate.value, .bool(false))
        preferences[clock, "ShowDate"] = .int(1)
        let all = await read("menuBar.clockDetails")
        XCTAssertEqual(all, .value(.bool(true), isDefault: false))
    }

    func testScreenshotFolderReadsAsAHomePath() async {
        let unset = await read("screenshots.folder")
        XCTAssertEqual(unset, .value(.string("~/Desktop"), isDefault: true))
        preferences["com.apple.screencapture", "location"] = .string("/Users/test/Screenshots/")
        let set = await read("screenshots.folder")
        XCTAssertEqual(set, .value(.string("~/Screenshots"), isDefault: false))
    }

    func testLibraryFolderAndDeletedApps() async {
        files.hidden["/Users/test/Library"] = false
        files.existing = ["/Applications/Pages.app"]
        let library = await read("finder.showLibrary")
        let pages = await read("appleApps.deletePages")
        let keynote = await read("appleApps.deleteKeynote")
        XCTAssertEqual(library, .value(.bool(true), isDefault: false))
        XCTAssertEqual(pages, .action(done: false))
        XCTAssertEqual(keynote, .action(done: true))
    }

    /// Unset software update keys mean macOS's default, which is on.
    func testSecurityUpdatesDefaultToOn() async {
        let unset = await read("security.autoSecurityUpdates")
        XCTAssertEqual(unset.value, .bool(true))
        preferences["/Library/Preferences/com.apple.SoftwareUpdate", "CriticalUpdateInstall", .system] = .bool(false)
        let off = await read("security.autoSecurityUpdates")
        XCTAssertEqual(off.value, .bool(false))
    }

    // MARK: Commands, with the output macOS really prints

    func testFirewallStealthAndGatekeeper() async {
        commands.set(.socketfilterfw, ["--getglobalstate"], "Firewall is enabled. (State = 1)")
        commands.set(.socketfilterfw, ["--getstealthmode"], "Firewall stealth mode is on")
        commands.set(.spctl, ["--status"], "assessments disabled")
        let firewall = await read("security.firewall")
        let stealth = await read("security.stealthMode")
        let gatekeeper = await read("security.gatekeeper")
        XCTAssertEqual(firewall, .value(.bool(true), isDefault: false))
        XCTAssertEqual(stealth, .value(.bool(true), isDefault: false))
        XCTAssertEqual(gatekeeper, .value(.bool(false), isDefault: false))
    }

    func testFirewallOffIsTheDefault() async {
        commands.set(.socketfilterfw, ["--getglobalstate"], "Firewall is disabled. (State = 0)")
        let firewall = await read("security.firewall")
        XCTAssertEqual(firewall, .value(.bool(false), isDefault: true))
    }

    func testWakeChimeAndScreenLock() async {
        commands.set(.pmset, ["-g"], "System-wide power settings:\nCurrently in use:\n standby              1\n womp                 0\n sleep                1")
        commands.set(.nvram, ["StartupMute"], "StartupMute\t%01")
        commands.set(.sysadminctl, ["-screenLock", "status"], "2026-11-18 sysadminctl[123:456] screenLock delay is immediate")
        let wake = await read("network.wakeForNetwork")
        let chime = await read("sound.startupChime")
        let lock = await read("privacy.lockImmediately")
        XCTAssertEqual(wake.value, .bool(false))
        XCTAssertEqual(chime, .value(.bool(false), isDefault: false))
        XCTAssertEqual(lock.value, .bool(true))
    }

    func testChimeNeverMutedPlays() async {
        commands.set(.nvram, ["StartupMute"], status: 1, "nvram: Error getting variable - 'StartupMute': (iokit/common) data was not found")
        let chime = await read("sound.startupChime")
        XCTAssertEqual(chime, .value(.bool(true), isDefault: true))
    }

    func testRemoteLogin() async {
        commands.set(.launchctl, ["print-disabled", "system"], "disabled services = {\n\t\"com.apple.ftp-proxy\" => disabled\n}")
        let notListed = await read("security.remoteLogin")
        XCTAssertEqual(notListed, .value(.bool(false), isDefault: true))
        commands.set(.launchctl, ["print-disabled", "system"], "disabled services = {\n\t\"com.openssh.sshd\" => enabled\n}")
        let enabled = await read("security.remoteLogin")
        XCTAssertEqual(enabled.value, .bool(true))
    }

    func testDNSServers() async {
        commands.set(.networksetup, ["-getdnsservers", "Wi-Fi"], "There aren't any DNS Servers set on Wi-Fi.\n")
        let automatic = await read("network.dns")
        XCTAssertEqual(automatic, .value(.strings([]), isDefault: true))
        commands.set(.networksetup, ["-getdnsservers", "Wi-Fi"], "9.9.9.9\n149.112.112.112\n")
        let quad9 = await read("network.dns")
        XCTAssertEqual(quad9, .value(.strings(["9.9.9.9", "149.112.112.112"]), isDefault: false))
        commands.set(.networksetup, ["-getdnsservers", "Wi-Fi"], status: 4, "Wi-Fi is not a recognized network service.\n** Error: The parameters were not valid.")
        let noWiFi = await read("network.dns")
        XCTAssertEqual(noWiFi, .unknown(.unavailable))
    }

    /// A tool that couldn't run reads as unknown, never as a guess.
    func testFailedCommandIsUnknown() async {
        let firewall = await read("security.firewall")
        XCTAssertEqual(firewall, .unknown(.failed))
    }

    func testEverySettingGetsAReading() async {
        let readings = await reader.readAll()
        XCTAssertEqual(Set(readings.keys), Set(Catalog.all.map(\.id)))
    }
}
