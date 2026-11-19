import XCTest
@testable import Sammy

@MainActor
final class SettingsModelTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var preferences: FakePreferences!
    private var model: SettingsModel!

    /// Settings suites named by a full path live in that folder, so the tests never leave files
    /// in ~/Library/Preferences.
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyModelTests-\(UUID().uuidString)")

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        suiteName = Self.folder.appendingPathComponent(UUID().uuidString).path
        defaults = UserDefaults(suiteName: suiteName)
        preferences = FakePreferences()
        model = makeModel()
    }

    override class func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func makeModel() -> SettingsModel {
        let files = FakeFiles()
        let services = SammyServices(
            reader: SettingsReader(preferences: preferences, commands: FakeCommands(), files: files, hasFullDiskAccess: true),
            applier: SettingsApplier(preferences: preferences, files: files),
            history: HistoryFile(url: nil),
            relauncher: FakeRelauncher(),
            isDryRun: false
        )
        return SettingsModel(services: services, defaults: defaults)
    }

    private var shownIDs: Set<String> {
        Set(model.shownCategories.flatMap { $0.settings.map(\.id) })
    }

    func testShowsEverythingAtFirst() {
        XCTAssertFalse(model.isFiltered)
        XCTAssertEqual(model.shownCount, Catalog.all.count)
        XCTAssertEqual(model.shownCategories.map(\.category), Category.allCases)
    }

    /// Ticking tags shows settings with any of them.
    func testTagsShowAnyOfTheTicked() {
        model.selectedTags = [.opsec]
        let opsec = Set(Catalog.all.filter { $0.tags.contains(.opsec) }.map(\.id))
        XCTAssertEqual(shownIDs, opsec)
        model.selectedTags = [.opsec, .speed]
        let either = Set(Catalog.all.filter { $0.tags.contains(.opsec) || $0.tags.contains(.speed) }.map(\.id))
        XCTAssertEqual(shownIDs, either)
        XCTAssertTrue(model.isFiltered)
    }

    func testRatingsAndTagsCombine() {
        model.selectedRatings = [.risky]
        XCTAssertEqual(model.shownCount, 4)
        model.selectedTags = [.opsec]
        XCTAssertTrue(shownIDs.allSatisfy { Catalog.setting($0)?.rating == .risky && Catalog.setting($0)?.tags.contains(.opsec) == true })
        model.showEverything()
        XCTAssertEqual(model.shownCount, Catalog.all.count)
    }

    func testSidebarNarrowsToOneCategory() {
        model.selection = .category(.dock)
        XCTAssertEqual(model.shownCategories.map(\.category), [.dock])
        XCTAssertEqual(model.count(in: .finder), Catalog.all.filter { $0.category == .finder }.count, "Sidebar counts ignore the sidebar's own choice")
    }

    /// Search covers titles, notes, and the preference key itself.
    func testSearchFindsByWordsAndKeys() {
        model.searchText = "autohide-delay"
        XCTAssertEqual(shownIDs, ["dock.autohideDelay"])
        model.searchText = "hidden dock delay"
        XCTAssertTrue(shownIDs.contains("dock.autohideDelay"))
        model.searchText = "nothing matches this"
        XCTAssertEqual(model.shownCount, 0)
    }

    func testChangedAndNotSuggested() async {
        preferences["com.apple.dock", "show-recents"] = .bool(false)
        preferences["com.apple.dock", "autohide"] = .bool(false)
        await model.refresh()

        model.show = .changed
        XCTAssertTrue(shownIDs.contains("dock.showRecents"))
        XCTAssertFalse(shownIDs.contains("dock.autohide"), "Written, but the same as macOS's value")
        XCTAssertFalse(shownIDs.contains("dock.bounceOnLaunch"), "Never written")

        model.show = .notSuggested
        XCTAssertFalse(shownIDs.contains("dock.showRecents"), "Already off, as suggested")
        XCTAssertTrue(shownIDs.contains("dock.autohide"), "Sammy suggests hiding the Dock")
        XCTAssertTrue(shownIDs.contains("dock.clearApps"), "An action not yet done")
    }

    /// The filters are preferences, kept between launches.
    func testFiltersPersist() {
        model.selectedTags = [.privacy, .opsec]
        model.selectedRatings = [.recommended]
        model.show = .changed
        let next = makeModel()
        XCTAssertEqual(next.selectedTags, [.privacy, .opsec])
        XCTAssertEqual(next.selectedRatings, [.recommended])
        XCTAssertEqual(next.show, .changed)
    }

    // MARK: Changing and undoing

    func testChangeUndoAndHistory() async {
        await model.refresh()
        let recents = Catalog.setting("dock.showRecents")!
        await model.change(recents, to: .bool(false), undoManager: nil)
        XCTAssertEqual(model.reading(of: recents), .value(.bool(false), isDefault: false))
        XCTAssertEqual(model.history.map(\.settingID), ["dock.showRecents"])
        XCTAssertEqual(model.history.last?.summary, "Off")

        await model.change(recents, to: .bool(true), undoManager: nil)
        XCTAssertFalse(model.canUndo(model.history[0]), "Only a setting's latest change can be undone")
        XCTAssertTrue(model.canUndo(model.history[1]))

        await model.undo(model.history[1])
        XCTAssertEqual(model.reading(of: recents)?.value, .bool(false))
        await model.undo(model.history[0])
        XCTAssertEqual(model.reading(of: recents), .value(.bool(true), isDefault: true), "Back to never set")
        XCTAssertTrue(model.history.isEmpty)
    }

    func testUndoAllPutsEverythingBack() async {
        await model.refresh()
        await model.change(Catalog.setting("dock.showRecents")!, to: .bool(false), undoManager: nil)
        await model.change(Catalog.setting("finder.pathBar")!, to: .bool(true), undoManager: nil)
        await model.change(Catalog.setting("windows.hotCornersOff")!, to: nil, undoManager: nil)
        XCTAssertEqual(model.history.count, 3)
        await model.undoAll()
        XCTAssertTrue(model.history.isEmpty)
        XCTAssertTrue(preferences.storage.isEmpty, "Nothing Sammy wrote is left")
    }

    func testLockedSettingsSayWhy() async {
        await model.refresh()
        XCTAssertNil(model.blocker(for: Catalog.setting("dock.autohide")!))
        XCTAssertNotNil(model.blocker(for: Catalog.setting("security.guestUser")!))
        XCTAssertNotNil(model.blocker(for: Catalog.setting("network.bonjour")!))
        await model.change(Catalog.setting("security.guestUser")!, to: .bool(true), undoManager: nil)
        XCTAssertTrue(model.history.isEmpty)
    }

    /// The history survives quitting, so changes can be undone later.
    func testHistoryIsKeptAcrossLaunches() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SammyHistory-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = HistoryFile(url: url)
        let entry = HistoryEntry(
            settingID: "dock.showRecents", value: .bool(false), summary: "Off",
            restores: [.preference(PreferenceKey(domain: "com.apple.dock", key: "show-recents", scope: .user), nil)]
        )
        await file.save([entry])
        let loaded = await file.load()
        XCTAssertEqual(loaded, [entry])
    }

    func testValueLabels() {
        let animation = Catalog.setting("dock.autohideAnimation")!
        let effect = Catalog.setting("dock.minimizeEffect")!
        let lookUp = Catalog.setting("privacy.lookUpSuggestions")!
        let dns = Catalog.setting("network.dns")!
        XCTAssertEqual(ValueLabel.text(.double(0.25), for: animation), "0.25 s")
        XCTAssertEqual(ValueLabel.text(.string("scale"), for: effect), "Scale")
        XCTAssertEqual(ValueLabel.text(.bool(true), for: lookUp), "Off", "Stored as …Disabled")
        XCTAssertEqual(ValueLabel.text(.strings(["8.8.8.8"]), for: dns), "8.8.8.8")
        XCTAssertEqual(ValueLabel.text(.strings([]), for: dns), "Automatic, from the router")
    }
}
