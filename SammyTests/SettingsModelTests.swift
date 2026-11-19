import XCTest
@testable import Sammy

@MainActor
final class SettingsModelTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var preferences: FakePreferences!
    private var model: SettingsModel!

    override func setUp() async throws {
        suiteName = "SammySettingsModelTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        preferences = FakePreferences()
        model = makeModel()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func makeModel() -> SettingsModel {
        let reader = SettingsReader(preferences: preferences, commands: FakeCommands(), files: FakeFiles(), hasFullDiskAccess: true)
        return SettingsModel(reader: reader, defaults: defaults)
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
