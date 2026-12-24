import XCTest
@testable import Sammy

final class SettingsApplierTests: XCTestCase {
    private var preferences: FakePreferences!
    private var files: FakeFiles!
    private var applier: SettingsApplier!

    override func setUp() {
        preferences = FakePreferences()
        files = FakeFiles()
        applier = SettingsApplier(preferences: preferences, files: files, commands: FakeCommands())
    }

    private func setting(_ id: String) -> Setting { Catalog.setting(id)! }

    func testSwitchWritesAndUndoesBackToUnset() throws {
        let restores = try applier.apply(setting("dock.showRecents"), to: .bool(false))
        XCTAssertEqual(preferences["com.apple.dock", "show-recents"], .bool(false))
        try applier.undo(restores)
        XCTAssertNil(preferences["com.apple.dock", "show-recents"], "Never set before, so not set after undo")
    }

    func testUndoPutsBackThePreviousValue() throws {
        preferences["com.apple.dock", "autohide-delay"] = .double(0.3)
        let restores = try applier.apply(setting("dock.autohideDelay"), to: .double(0.125))
        XCTAssertEqual(preferences["com.apple.dock", "autohide-delay"], .double(0.125))
        try applier.undo(restores)
        XCTAssertEqual(preferences["com.apple.dock", "autohide-delay"], .double(0.3))
    }

    /// "Look Up suggestions" off is stored as LookupSuggestionsDisabled = true.
    func testInvertedSwitchStoresItsOwnValue() throws {
        let lookUp = setting("privacy.lookUpSuggestions")
        guard case .toggle(_, let off) = lookUp.control else { return XCTFail() }
        _ = try applier.apply(lookUp, to: off)
        XCTAssertEqual(preferences["com.apple.lookup.shared", "LookupSuggestionsDisabled"], .bool(true))
    }

    func testNumbersAreStoredInTheirTypeAndRange() throws {
        _ = try applier.apply(setting("dock.iconSize"), to: .double(47.6))
        XCTAssertEqual(preferences["com.apple.dock", "tilesize"], .int(48))
        XCTAssertThrowsError(try applier.apply(setting("dock.autohideDelay"), to: .double(9))) {
            XCTAssertEqual($0 as? ApplyError, .invalidValue)
        }
        XCTAssertThrowsError(try applier.apply(setting("dock.minimizeEffect"), to: .string("explode")))
    }

    /// Admin settings go through the admin batch, never straight through; the restart queue and
    /// the login password come later.
    func testOnlyDirectSettingsApplyDirectly() {
        for id in ["security.guestUser", "security.firewall", "network.bonjour", "network.dns", "privacy.lockImmediately", "appleApps.deletePages"] {
            XCTAssertFalse(SettingsApplier.supports(setting(id)), id)
            XCTAssertThrowsError(try applier.apply(setting(id), to: .bool(false)), id)
        }
        XCTAssertTrue(preferences.storage.isEmpty)
    }

    func testHotCornersAndUndo() throws {
        preferences["com.apple.dock", "wvous-br-corner"] = .int(14)
        let restores = try applier.apply(setting("windows.hotCornersOff"), to: nil)
        for corner in ["tl", "tr", "bl", "br"] {
            XCTAssertEqual(preferences["com.apple.dock", "wvous-\(corner)-corner"], .int(1))
            XCTAssertEqual(preferences["com.apple.dock", "wvous-\(corner)-modifier"], .int(0))
        }
        try applier.undo(restores)
        XCTAssertEqual(preferences["com.apple.dock", "wvous-br-corner"], .int(14), "Quick Note comes back")
        XCTAssertNil(preferences["com.apple.dock", "wvous-tl-corner"])
    }

    /// The Dock's apps are a list of dictionaries; undo has to bring them back exactly.
    func testClearingTheDockUndoesExactly() throws {
        let key = PreferenceKey(domain: "com.apple.dock", key: "persistent-apps", scope: .user)
        let original = StoredValue(propertyList: [["tile-type": "file-tile", "tile-data": ["file-label": "Safari"]]])!
        preferences.storage[key] = original
        let restores = try applier.apply(setting("dock.clearApps"), to: nil)
        XCTAssertEqual(preferences.count(for: key), 0)
        try applier.undo(restores)
        XCTAssertEqual(preferences.storage[key], original)
    }

    func testTapToClickWritesEveryPlaceItLives() throws {
        _ = try applier.apply(setting("trackpad.tapToClick"), to: .bool(true))
        XCTAssertEqual(preferences["com.apple.AppleMultitouchTrackpad", "Clicking"], .bool(true))
        XCTAssertEqual(preferences["com.apple.driver.AppleBluetoothMultitouch.trackpad", "Clicking"], .bool(true))
        XCTAssertEqual(preferences[PreferenceKey.globalDomain, "com.apple.mouse.tapBehavior", .currentHost], .int(1))
    }

    /// Three-finger swipes make way for the drag, everywhere macOS keeps them, and undo brings
    /// back exactly what was there.
    func testThreeFingerDragWritesEveryPlaceItLives() throws {
        preferences["com.apple.AppleMultitouchTrackpad", "TrackpadThreeFingerHorizSwipeGesture"] = .int(1)
        let restores = try applier.apply(setting("trackpad.threeFingerDrag"), to: .bool(true))
        for trackpad in ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"] {
            XCTAssertEqual(preferences[trackpad, "TrackpadThreeFingerDrag"], .bool(true))
            XCTAssertEqual(preferences[trackpad, "TrackpadThreeFingerHorizSwipeGesture"], .int(0))
            XCTAssertEqual(preferences[trackpad, "TrackpadThreeFingerVertSwipeGesture"], .int(0))
        }
        XCTAssertEqual(preferences[PreferenceKey.globalDomain, "com.apple.trackpad.threeFingerDragGesture", .currentHost], .int(1))
        XCTAssertEqual(preferences[PreferenceKey.globalDomain, "com.apple.trackpad.threeFingerHorizSwipeGesture", .currentHost], .int(0))
        try applier.undo(restores)
        XCTAssertEqual(preferences.storage.count, 1)
        XCTAssertEqual(preferences["com.apple.AppleMultitouchTrackpad", "TrackpadThreeFingerHorizSwipeGesture"], .int(1))
    }

    /// A change that fails partway puts back what it already did.
    func testFailurePartwayRollsBack() {
        preferences.failingDomains = ["com.apple.driver.AppleBluetoothMultitouch.trackpad"]
        XCTAssertThrowsError(try applier.apply(setting("trackpad.tapToClick"), to: .bool(true)))
        XCTAssertNil(preferences["com.apple.AppleMultitouchTrackpad", "Clicking"], "The first write was undone")
    }

    /// Any speed counts as acceleration on; only -1 is off, and undo brings back the exact speed.
    func testMouseAcceleration() async throws {
        let reader = SettingsReader(preferences: preferences, commands: FakeCommands(), files: files, hasFullDiskAccess: true)
        let mouse = setting("trackpad.mouseAcceleration")
        let unset = await reader.reading(of: mouse)
        XCTAssertEqual(unset, .value(.bool(true), isDefault: true))
        preferences[PreferenceKey.globalDomain, "com.apple.mouse.scaling"] = .double(1.5)
        let custom = await reader.reading(of: mouse)
        XCTAssertEqual(custom.value, .bool(true), "A custom speed isn't \"off\"")

        let restores = try applier.apply(mouse, to: .bool(false))
        XCTAssertEqual(preferences[PreferenceKey.globalDomain, "com.apple.mouse.scaling"], .double(-1))
        let off = await reader.reading(of: mouse)
        XCTAssertEqual(off.value, .bool(false))
        try applier.undo(restores)
        XCTAssertEqual(preferences[PreferenceKey.globalDomain, "com.apple.mouse.scaling"], .double(1.5))
    }

    func testLibraryFolderShowsAndUndoes() throws {
        files.hidden["/Users/test/Library"] = true
        let restores = try applier.apply(setting("finder.showLibrary"), to: .bool(true))
        XCTAssertEqual(files.hidden["/Users/test/Library"], false)
        try applier.undo(restores)
        XCTAssertEqual(files.hidden["/Users/test/Library"], true)
    }

    func testScreenshotFolderIsMadeAndExpanded() throws {
        _ = try applier.apply(setting("screenshots.folder"), to: .string("~/Screenshots"))
        XCTAssertTrue(files.existing.contains("/Users/test/Screenshots"))
        XCTAssertEqual(preferences["com.apple.screencapture", "location"], .string("/Users/test/Screenshots"))
        XCTAssertThrowsError(try applier.apply(setting("screenshots.folder"), to: .string("Screenshots")), "Not a full path")
    }

    func testFinderHomeAndTextEditEncodingTurnOff() throws {
        _ = try applier.apply(setting("finder.newWindowsHome"), to: .bool(true))
        XCTAssertEqual(preferences["com.apple.finder", "NewWindowTargetPath"], .string("file:///Users/test/"))
        _ = try applier.apply(setting("finder.newWindowsHome"), to: .bool(false))
        XCTAssertEqual(preferences["com.apple.finder", "NewWindowTarget"], .string("PfAF"))
        XCTAssertNil(preferences["com.apple.finder", "NewWindowTargetPath"])

        _ = try applier.apply(setting("textEdit.utf8"), to: .bool(true))
        XCTAssertEqual(preferences["com.apple.TextEdit", "PlainTextEncoding"], .int(4))
        _ = try applier.apply(setting("textEdit.utf8"), to: .bool(false))
        XCTAssertNil(preferences["com.apple.TextEdit", "PlainTextEncoding"])
    }

    /// Every switch Sammy can change reads back the way it was set, on and off.
    func testEverySupportedSwitchReadsBackWhatItWrote() async throws {
        let reader = SettingsReader(preferences: preferences, commands: FakeCommands(), files: files, hasFullDiskAccess: true)
        for setting in Catalog.all where SettingsApplier.supports(setting) {
            guard case .toggle(let on, let off) = setting.control else { continue }
            for value in [on, off] {
                _ = try applier.apply(setting, to: value)
                let reading = await reader.reading(of: setting)
                XCTAssertEqual(reading.value.flatMap(setting.isOn), setting.isOn(value), "\(setting.id) set to \(value)")
            }
        }
    }

    // MARK: The real stores, on a throwaway file only

    /// CFPreferences takes a full path as a domain, so the real store can be tested on a file in a
    /// temporary folder, never in ~/Library/Preferences.
    private static let scratchFolder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyScratch-\(UUID().uuidString)")
    private let scratch = PreferenceKey(domain: SettingsApplierTests.scratchFolder.appendingPathComponent("Scratch").path, key: "flag", scope: .user)

    override class func tearDown() {
        try? FileManager.default.removeItem(at: scratchFolder)
        super.tearDown()
    }

    /// Writes, reads, copies, and removes a key through CFPreferences, on a domain no app uses.
    func testSystemPreferencesRoundTrip() throws {
        let store = SystemPreferences()
        XCTAssertNil(store.value(for: scratch))
        try store.write(.bool(true), for: scratch)
        XCTAssertEqual(store.value(for: scratch), .bool(true))
        let copy = store.stored(for: scratch)
        try store.restore(nil, for: scratch)
        XCTAssertNil(store.value(for: scratch))
        try store.restore(copy, for: scratch)
        XCTAssertEqual(store.value(for: scratch), .bool(true))
        XCTAssertThrowsError(try store.write(.bool(true), for: PreferenceKey(domain: "/Library/Preferences/x", key: "y", scope: .system)))
    }

    /// Safari reads its container's preferences, not ~/Library/Preferences.
    func testSafariGoesToItsContainer() {
        XCTAssertEqual(SystemPreferences.fileDomain(for: "com.apple.Safari", home: "/Users/test"),
                       "/Users/test/Library/Containers/com.apple.Safari/Data/Library/Preferences/com.apple.Safari")
        XCTAssertEqual(SystemPreferences.fileDomain(for: "com.apple.dock", home: "/Users/test"), "com.apple.dock")
        for setting in Catalog.all where setting.category == .safari {
            XCTAssertTrue(setting.needs.contains(.fullDiskAccess), setting.id)
        }
    }

    /// A dry run shows the change in Sammy but never writes it.
    func testDryRunNeverWrites() throws {
        let dryRun = DryRunPreferences()
        try dryRun.write(.bool(true), for: scratch)
        XCTAssertEqual(dryRun.value(for: scratch), .bool(true))
        XCTAssertNil(SystemPreferences().value(for: scratch), "Nothing reached the real preferences")
        try dryRun.restore(nil, for: scratch)
        XCTAssertNil(dryRun.value(for: scratch))
    }
}
