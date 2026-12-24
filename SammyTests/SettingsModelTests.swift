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
    private nonisolated static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyModelTests-\(UUID().uuidString)")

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

    private var admin = FakeAdminRunner()
    private var commands = FakeCommands()
    private var restarter = FakeRestarter()

    private func makeModel() -> SettingsModel {
        let files = FakeFiles()
        let services = SammyServices(
            reader: SettingsReader(preferences: preferences, commands: commands, files: files, hasFullDiskAccess: true),
            applier: SettingsApplier(preferences: preferences, files: files, commands: commands),
            history: HistoryFile(url: nil),
            relauncher: FakeRelauncher(),
            admin: admin,
            restarter: restarter,
            isDryRun: false
        )
        return SettingsModel(services: services, defaults: defaults)
    }

    private var shownIDs: Set<String> {
        Set(model.shownCategories.flatMap { $0.settings.map(\.id) })
    }

    func testShowsEverythingAtFirst() {
        XCTAssertFalse(model.isFiltered)
        XCTAssertEqual(model.shownCount, Catalog.all.filter { $0.retired == nil }.count)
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
        XCTAssertEqual(model.shownCount, Catalog.all.filter { $0.rating == .risky && $0.retired == nil }.count)
        model.selectedTags = [.opsec]
        XCTAssertTrue(shownIDs.allSatisfy { Catalog.setting($0)?.rating == .risky && Catalog.setting($0)?.tags.contains(.opsec) == true })
        model.showEverything()
        XCTAssertEqual(model.shownCount, model.listedCount)
    }

    func testSidebarNarrowsToOneCategory() {
        model.selection = .category(.dock)
        XCTAssertEqual(model.shownCategories.map(\.category), [.dock])
        XCTAssertEqual(model.count(in: .finder), Catalog.all.filter { $0.category == .finder && $0.retired == nil }.count, "Sidebar counts ignore the sidebar's own choice")
    }

    /// Search covers titles, notes, and the preference key itself.
    func testSidebarGroupShowsItsCategories() {
        model.selection = .group(.input)
        XCTAssertEqual(model.shownCategories.map(\.category), [.keyboard, .trackpad, .sound])
        XCTAssertEqual(model.shownCount, model.count(in: .input))
        XCTAssertEqual(CategoryGroup.allCases.map { model.count(in: $0) }.reduce(0, +), model.totalCount)
    }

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

    // MARK: What this macOS supports

    /// Settings macOS stopped reading aren't listed, but History can still undo them.
    func testRetiredSettingsAreHiddenButUndoable() async {
        let retired = Catalog.all.filter { $0.retired != nil }
        XCTAssertEqual(Set(retired.map(\.id)), ["menuBar.clockFormat", "security.downloadWarning", "finder.removeOldTrash"])
        XCTAssertEqual(model.listedCount, Catalog.all.count - retired.count)
        model.searchText = "clock format"
        XCTAssertFalse(model.shownCategories.flatMap(\.settings).contains { $0.id == "menuBar.clockFormat" })
        model.searchText = ""

        let entry = HistoryEntry(
            settingID: "menuBar.clockFormat", value: .string("HH:mm"), summary: "HH:mm",
            restores: [.preference(PreferenceKey(domain: "com.apple.menuextra.clock", key: "DateFormat", scope: .user), nil)]
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SammyHistory-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        await HistoryFile(url: url).save([entry])
        XCTAssertEqual(model.setting(for: entry)?.title, "Clock format", "Still named in History")
    }

    /// A change macOS doesn't keep is flagged, so a key this macOS ignores shows itself.
    func testChangesAreReadBackAndFlaggedIfNotKept() async throws {
        model.verifyDelay = .zero
        await model.refresh()
        preferences.ignoredKeys = [PreferenceKey(domain: "com.apple.dock", key: "show-recents", scope: .user)]
        await model.change(Catalog.setting("dock.showRecents")!, to: .bool(false), undoManager: nil)
        await model.change(Catalog.setting("finder.pathBar")!, to: .bool(true), undoManager: nil)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(model.notKept, ["dock.showRecents"])

        await model.undo(model.history.first { $0.settingID == "dock.showRecents" }!)
        XCTAssertTrue(model.notKept.isEmpty, "Undone, so nothing to flag")
    }

    // MARK: After quitting or a restart

    private func services(lists: URL) -> SammyServices {
        let files = FakeFiles()
        return SammyServices(
            reader: SettingsReader(preferences: preferences, commands: commands, files: files, hasFullDiskAccess: true),
            applier: SettingsApplier(preferences: preferences, files: files, commands: commands),
            history: HistoryFile(url: lists.appendingPathComponent("History.json")),
            waiting: WaitingFile(url: lists.appendingPathComponent("Waiting.json")),
            relauncher: FakeRelauncher(),
            admin: admin,
            restarter: restarter,
            isDryRun: false
        )
    }

    /// The Mac restarting used to drop these without a word.
    func testWaitingChangesSurviveARestart() async {
        let lists = Self.folder.appendingPathComponent(UUID().uuidString)
        commands.set(.socketfilterfw, ["--getglobalstate"], "Firewall is disabled. (State = 0)")
        let before = SettingsModel(services: services(lists: lists), defaults: defaults)
        await before.refresh()
        await before.change(Catalog.setting("security.guestUser")!, to: .bool(true), undoManager: nil)
        await before.change(Catalog.setting("security.firewall")!, to: .bool(true), undoManager: nil)
        await before.change(Catalog.setting("network.bonjour")!, to: .bool(true), undoManager: nil)
        await before.finishSaving()

        let after = SettingsModel(services: services(lists: lists), defaults: defaults)
        await after.refresh()
        XCTAssertEqual(after.pendingAdmin.map(\.settingID), ["security.guestUser", "security.firewall"])
        XCTAssertEqual(after.restartQueue.map(\.settingID), ["network.bonjour"])
        XCTAssertEqual(after.unappliedCount, 3)

        // Turned on in System Settings meanwhile: nothing left to do for it.
        commands.set(.socketfilterfw, ["--getglobalstate"], "Firewall is enabled. (State = 1)")
        await after.refresh()
        XCTAssertEqual(after.pendingAdmin.map(\.settingID), ["security.guestUser"])

        after.discardPending()
        after.discardRestartQueue()
        await after.finishSaving()
        let last = SettingsModel(services: services(lists: lists), defaults: defaults)
        await last.refresh()
        XCTAssertEqual(last.unappliedCount, 0, "Discarded for good")
    }

    /// What macOS put back during a restart is found at the next launch, and can be set again.
    func testSettingsARestartUndidAreFoundAndAppliedAgain() async {
        let lists = Self.folder.appendingPathComponent(UUID().uuidString)
        let before = SettingsModel(services: services(lists: lists), defaults: defaults)
        await before.refresh()
        await before.change(Catalog.setting("trackpad.threeFingerDrag")!, to: .bool(true), undoManager: nil)
        await before.change(Catalog.setting("dock.showRecents")!, to: .bool(false), undoManager: nil)
        await before.change(Catalog.setting("finder.pathBar")!, to: .bool(true), undoManager: nil)
        XCTAssertTrue(before.changedSince.isEmpty)

        preferences["com.apple.AppleMultitouchTrackpad", "TrackpadThreeFingerDrag"] = .bool(false)
        preferences["com.apple.dock", "show-recents"] = nil
        let after = SettingsModel(services: services(lists: lists), defaults: defaults)
        await after.refresh()
        XCTAssertEqual(Set(after.changedSince.map(\.id)), ["trackpad.threeFingerDrag", "dock.showRecents"])
        XCTAssertEqual(after.waitingCount, 2)

        after.reviewChangedSince()
        after.review?.chosen = ["trackpad.threeFingerDrag"]
        await after.applyReview(undoManager: nil)
        XCTAssertEqual(preferences["com.apple.AppleMultitouchTrackpad", "TrackpadThreeFingerDrag"], .bool(true))
        XCTAssertEqual(after.changedSince.map(\.id), ["dock.showRecents"])

        after.leaveAsIs()
        XCTAssertTrue(after.changedSince.isEmpty)
        let last = SettingsModel(services: services(lists: lists), defaults: defaults)
        await last.refresh()
        XCTAssertTrue(last.changedSince.isEmpty, "Left as it is, so it isn't brought up again")
    }

    /// Text macOS stores a little differently from how it was typed still counts as kept.
    func testATypedPathCountsAsKept() async {
        let lists = Self.folder.appendingPathComponent(UUID().uuidString)
        let before = SettingsModel(services: services(lists: lists), defaults: defaults)
        await before.refresh()
        await before.change(Catalog.setting("screenshots.folder")!, to: .string("~/Pictures/Shots "), undoManager: nil)
        let after = SettingsModel(services: services(lists: lists), defaults: defaults)
        await after.refresh()
        XCTAssertEqual(after.changedSince.map(\.id), [])
    }

    /// TextEdit reads only its own container, which macOS makes when it first opens.
    func testAnAppNeverOpenedSaysSo() async {
        preferences.neverOpened = ["com.apple.TextEdit"]
        await model.refresh()
        let richText = Catalog.setting("textEdit.richText")!
        XCTAssertEqual(model.reading(of: richText), .unknown(.neverOpened(.textEdit)))
        XCTAssertEqual(model.blocker(for: richText), "Open TextEdit once first, so macOS makes the place its settings live.")
        XCTAssertNil(model.blocker(for: Catalog.setting("dock.showRecents")!))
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
        XCTAssertNil(model.blocker(for: Catalog.setting("security.guestUser")!), "Admin settings can be changed now")
        XCTAssertNil(model.blocker(for: Catalog.setting("network.bonjour")!), "Goes to the restart queue")
        XCTAssertNotNil(model.blocker(for: Catalog.setting("privacy.lockImmediately")!), "Needs the login password")
    }

    // MARK: Admin changes

    /// An admin change waits for the password instead of applying.
    func testAdminChangesWaitAsPending() async {
        await model.refresh()
        let guest = Catalog.setting("security.guestUser")!
        await model.change(guest, to: .bool(true), undoManager: nil)
        XCTAssertEqual(model.pendingAdmin.map(\.settingID), ["security.guestUser"])
        XCTAssertTrue(admin.calls.isEmpty, "No password asked yet")
        XCTAssertTrue(model.history.isEmpty)
        // Back to what the Mac has: nothing left to apply.
        await model.change(guest, to: .bool(false), undoManager: nil)
        XCTAssertTrue(model.pendingAdmin.isEmpty)
        await model.change(guest, to: .bool(true), undoManager: nil)
        model.discardPending()
        XCTAssertTrue(model.pendingAdmin.isEmpty)
    }

    /// Several admin changes ask for the password once, and each can be undone.
    func testOnePasswordForTheBatchAndUndo() async {
        commands.set(.socketfilterfw, ["--getglobalstate"], "Firewall is disabled. (State = 0)")
        await model.refresh()
        await model.change(Catalog.setting("security.guestUser")!, to: .bool(true), undoManager: nil)
        await model.change(Catalog.setting("security.firewall")!, to: .bool(true), undoManager: nil)
        await model.applyPending(undoManager: nil)

        XCTAssertEqual(admin.calls.count, 1, "One password for both")
        XCTAssertEqual(admin.calls[0].steps.count, 2)
        XCTAssertEqual(admin.calls[0].prompt, "Sammy needs an administrator password to change 2 settings.")
        XCTAssertTrue(model.pendingAdmin.isEmpty)
        XCTAssertEqual(Set(model.history.map(\.settingID)), ["security.guestUser", "security.firewall"])

        let firewall = model.history.first { $0.settingID == "security.firewall" }!
        XCTAssertEqual(firewall.restores, [.admin(.firewall(false))], "Undo turns it back off")
        await model.undo(firewall)
        XCTAssertEqual(admin.calls.count, 2)
        XCTAssertEqual(admin.calls[1].steps, [[.firewall(false)]])
        XCTAssertFalse(model.history.contains { $0.id == firewall.id })
    }

    /// Cancel at the password dialog changes nothing and keeps the changes pending, without an error.
    func testCancelKeepsChangesPending() async {
        await model.refresh()
        admin.answer = .canceled
        await model.change(Catalog.setting("security.guestUser")!, to: .bool(true), undoManager: nil)
        await model.applyPending(undoManager: nil)
        XCTAssertEqual(model.pendingAdmin.count, 1)
        XCTAssertTrue(model.history.isEmpty)
        XCTAssertNil(model.errorMessage)
    }

    func testPartialFailureKeepsWhatFailed() async {
        commands.set(.socketfilterfw, ["--getglobalstate"], "Firewall is disabled. (State = 0)")
        await model.refresh()
        admin.answer = .results([true, false])
        await model.change(Catalog.setting("security.guestUser")!, to: .bool(true), undoManager: nil)
        await model.change(Catalog.setting("security.firewall")!, to: .bool(true), undoManager: nil)
        await model.applyPending(undoManager: nil)
        XCTAssertEqual(model.history.map(\.settingID), ["security.guestUser"])
        XCTAssertEqual(model.pendingAdmin.map(\.settingID), ["security.firewall"])
        XCTAssertEqual(model.errorMessage, "Couldn't change: Firewall.")
    }

    // MARK: The restart queue

    /// Settings that can break things wait for a restart, whether or not they need a password.
    func testRiskySettingsWaitForRestart() async {
        await model.refresh()
        await model.change(Catalog.setting("network.bonjour")!, to: .bool(true), undoManager: nil)
        await model.change(Catalog.setting("security.downloadWarning")!, to: .bool(false), undoManager: nil)
        XCTAssertEqual(model.restartQueue.map(\.settingID), ["network.bonjour", "security.downloadWarning"])
        XCTAssertTrue(model.pendingAdmin.isEmpty)
        XCTAssertNil(preferences["com.apple.LaunchServices", "LSQuarantine"], "Nothing changed yet")
        XCTAssertTrue(admin.calls.isEmpty)
    }

    func testRestartAndApplyChangesThenRestartsOnce() async {
        await model.refresh()
        await model.change(Catalog.setting("network.captivePortal")!, to: .bool(false), undoManager: nil)
        await model.change(Catalog.setting("security.downloadWarning")!, to: .bool(false), undoManager: nil)
        await model.restartAndApply(undoManager: nil)

        XCTAssertEqual(admin.calls.count, 1)
        XCTAssertEqual(admin.calls[0].prompt, "Sammy needs an administrator password to change “Pop up Wi-Fi login pages” and restart.")
        XCTAssertEqual(preferences["com.apple.LaunchServices", "LSQuarantine"], .bool(false))
        XCTAssertEqual(restarter.restarts, 1)
        XCTAssertTrue(model.restartQueue.isEmpty)
        XCTAssertEqual(Set(model.history.map(\.settingID)), ["network.captivePortal", "security.downloadWarning"])
    }

    /// Cancel at the password: nothing changes and the Mac doesn't restart.
    func testCancelMeansNoRestart() async {
        await model.refresh()
        admin.answer = .canceled
        await model.change(Catalog.setting("network.bonjour")!, to: .bool(true), undoManager: nil)
        await model.change(Catalog.setting("security.downloadWarning")!, to: .bool(false), undoManager: nil)
        await model.restartAndApply(undoManager: nil)
        XCTAssertEqual(restarter.restarts, 0)
        XCTAssertEqual(model.restartQueue.count, 2)
        XCTAssertNil(preferences["com.apple.LaunchServices", "LSQuarantine"])
        XCTAssertTrue(model.history.isEmpty)
    }

    func testAFailedChangeMeansNoRestart() async {
        await model.refresh()
        admin.answer = .results([false])
        await model.change(Catalog.setting("network.bonjour")!, to: .bool(true), undoManager: nil)
        await model.restartAndApply(undoManager: nil)
        XCTAssertEqual(restarter.restarts, 0)
        XCTAssertEqual(model.restartQueue.map(\.settingID), ["network.bonjour"])
        XCTAssertEqual(model.errorMessage, "Couldn't change: Announce this Mac with Bonjour. Sammy didn't restart the Mac.")
    }

    func testRefusedRestartSaysToRestartByHand() async {
        await model.refresh()
        restarter.accepts = false
        await model.change(Catalog.setting("security.downloadWarning")!, to: .bool(false), undoManager: nil)
        await model.restartAndApply(undoManager: nil)
        XCTAssertEqual(preferences["com.apple.LaunchServices", "LSQuarantine"], .bool(false))
        XCTAssertEqual(model.errorMessage, "The changes are made. Restart your Mac from the Apple menu to finish.")
    }

    /// Undo All puts back direct and admin changes, with one password for the admin ones.
    func testUndoAllWithAdminChanges() async {
        await model.refresh()
        await model.change(Catalog.setting("dock.showRecents")!, to: .bool(false), undoManager: nil)
        await model.change(Catalog.setting("security.guestUser")!, to: .bool(true), undoManager: nil)
        await model.change(Catalog.setting("appleApps.deletePages")!, to: nil, undoManager: nil)
        await model.applyPending(undoManager: nil)
        XCTAssertEqual(model.history.count, 3)
        let pages = model.history.first { $0.settingID == "appleApps.deletePages" }!
        XCTAssertFalse(model.canUndo(pages), "Deleting an app can't be undone")

        await model.undoAll()
        XCTAssertEqual(admin.calls.count, 2, "Apply, then one password for undoing")
        XCTAssertEqual(admin.calls[1].steps, [[.systemDefault(path: "/Library/Preferences/com.apple.loginwindow", key: "GuestEnabled", value: nil)]])
        XCTAssertEqual(model.history.map(\.settingID), ["appleApps.deletePages"], "Only the deleted app stays listed")
        XCTAssertNil(preferences["com.apple.dock", "show-recents"])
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

    /// Every row says what's recommended, and whether the Mac already matches it.
    func testRecommendationOnEveryRow() {
        let recents = Catalog.setting("dock.showRecents")!
        let off = Recommendation(for: recents, shown: .value(.bool(false), isDefault: false))
        XCTAssertEqual(off?.text, "Off")
        XCTAssertEqual(off?.isFollowed, true)
        let on = Recommendation(for: recents, shown: .value(.bool(true), isDefault: true))
        XCTAssertEqual(on?.isFollowed, false)
        XCTAssertEqual(on?.value, .bool(false), "Use sets it to the recommendation")
        XCTAssertEqual(Recommendation(for: recents, shown: .unknown(.needsFullDiskAccess))?.isFollowed, false, "Still shown when unreadable")
        XCTAssertEqual(Recommendation(for: Catalog.setting("dock.autohideDelay")!, shown: nil)?.text, "0.125 s")
        XCTAssertNil(Recommendation(for: Catalog.setting("dock.clearApps")!, shown: .action(done: false)), "Actions have nothing to pick between")
        // An inverted key: "Look Up suggestions" is stored as …Disabled = true for off.
        let lookUp = Recommendation(for: Catalog.setting("privacy.lookUpSuggestions")!, shown: .value(.bool(true), isDefault: false))
        XCTAssertEqual(lookUp?.text, "Off")
        XCTAssertEqual(lookUp?.isFollowed, true)
    }

    /// Use goes through the normal path: direct settings change, admin ones wait as Pending.
    func testUseRecommendedFollowsTheUsualPath() async {
        await model.refresh()
        let recents = Catalog.setting("dock.showRecents")!
        await model.change(recents, to: recents.suggested, undoManager: nil)
        XCTAssertEqual(model.reading(of: recents)?.value, .bool(false))
        let guest = Catalog.setting("security.guestUser")!
        await model.change(Catalog.setting("security.guestUser")!, to: .bool(true), undoManager: nil)
        await model.change(guest, to: guest.suggested, undoManager: nil)
        XCTAssertTrue(model.pendingAdmin.isEmpty, "Already off, as recommended")
    }

    /// Private Wi-Fi Address only opens Wi-Fi settings: nothing to record or undo, and never
    /// "not set as suggested".
    func testGuideRowChangesNothing() async {
        await model.refresh()
        for id in ["network.privateWiFiAddress", "privacy.notificationPreviews"] {
            let guide = Catalog.setting(id)!
            XCTAssertTrue(guide.isGuide, id)
            await model.change(guide, to: nil, undoManager: nil)
            XCTAssertFalse(model.differsFromSuggestion(guide), id)
        }
        XCTAssertTrue(model.history.isEmpty)
        XCTAssertTrue(preferences.storage.isEmpty)
        XCTAssertEqual(SettingsPane.notifications.url?.absoluteString, "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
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

    // MARK: Menu bar

    /// The menu bar's count ignores the list's search and filters, and Show lists exactly those settings.
    func testMenuBarCountMatchesWhatShowLists() async {
        XCTAssertFalse(model.hasRead)
        preferences["com.apple.dock", "autohide"] = .bool(false)
        await model.refresh()
        XCTAssertTrue(model.hasRead)
        let count = model.notSuggestedCount
        XCTAssertGreaterThan(count, 0)

        model.searchText = "recents"
        model.selectedTags = [.privacy]
        model.selection = .category(.dock)
        XCTAssertEqual(model.notSuggestedCount, count, "Search and filters don't change it")

        model.showNotSuggested()
        XCTAssertEqual(model.selection, .all)
        XCTAssertTrue(model.searchText.isEmpty)
        XCTAssertEqual(model.shownCount, count)
        XCTAssertTrue(shownIDs.contains("dock.autohide"))
    }

    func testMenuBarOffersTheNewestChangeToUndo() async {
        await model.refresh()
        XCTAssertNil(model.latestUndoable)
        await model.change(Catalog.setting("dock.showRecents")!, to: .bool(false), undoManager: nil)
        await model.change(Catalog.setting("dock.autohide")!, to: .bool(true), undoManager: nil)
        XCTAssertEqual(model.latestUndoable?.settingID, "dock.autohide")

        await model.undo(model.latestUndoable!)
        XCTAssertEqual(model.latestUndoable?.settingID, "dock.showRecents", "Then the one before")
    }

    func testMenuBarCountsEverythingWaiting() async {
        await model.refresh()
        XCTAssertEqual(model.waitingCount, 0)
        await model.change(Catalog.setting("security.guestUser")!, to: .bool(true), undoManager: nil)
        await model.change(Catalog.setting("network.bonjour")!, to: .bool(true), undoManager: nil)
        XCTAssertEqual(model.waitingCount, 2, "One for the password, one for a restart")
        model.discardPending()
        XCTAssertEqual(model.waitingCount, 1)
    }

    // MARK: Use Recommended

    /// The review lists every Recommended setting not followed yet; applying makes the ticked
    /// ones, with one password for the admin ones and the risky ones queued for a restart.
    func testUseRecommendedReviewsThenAppliesTheTicked() async throws {
        commands.set(.socketfilterfw, ["--getglobalstate"], "Firewall is disabled. (State = 0)")
        await model.refresh()
        model.reviewRecommended()
        let review = try XCTUnwrap(model.review)
        XCTAssertEqual(review.chosen.count, review.changes.count, "All ticked at first")
        for change in review.changes {
            XCTAssertEqual(change.setting.rating, .recommended)
            XCTAssertFalse(change.setting.isGuide)
            XCTAssertEqual(change.value, change.setting.suggested)
        }
        XCTAssertTrue(review.changes.contains { $0.id == "security.firewall" }, "An admin setting")
        let direct = review.changes.filter { !$0.setting.needsAdmin && !$0.setting.waitsForRestart }
        let admin = review.changes.filter { $0.setting.needsAdmin && !$0.setting.waitsForRestart }
        let restart = review.changes.filter(\.setting.waitsForRestart)
        let kept = try XCTUnwrap(direct.first)
        model.review?.chosen.remove(kept.id)

        await model.applyReview(undoManager: nil)
        XCTAssertNil(model.review)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(self.admin.calls.count, 1, "One password for every admin change")
        XCTAssertEqual(self.admin.calls[0].steps.count, admin.count)
        XCTAssertEqual(Set(model.history.map(\.settingID)), Set((direct.dropFirst() + admin).map(\.id)))
        XCTAssertEqual(Set(model.restartQueue.map(\.settingID)), Set(restart.map(\.id)))
        XCTAssertTrue(model.pendingAdmin.isEmpty)
        // Admin settings are read again afterwards, and the fake password runner doesn't change
        // what's read, so they still show; the unticked one is the only other left.
        XCTAssertEqual(Set(model.recommendedChanges.map(\.id)), Set([kept.id] + admin.map(\.id)))
    }

    /// Cancel at the password dialog leaves the admin changes pending, like a single change.
    func testUseRecommendedCancelKeepsAdminChangesPending() async throws {
        commands.set(.socketfilterfw, ["--getglobalstate"], "Firewall is disabled. (State = 0)")
        await model.refresh()
        admin.answer = .canceled
        model.reviewRecommended()
        let admin = try XCTUnwrap(model.review).changes.filter { $0.setting.needsAdmin && !$0.setting.waitsForRestart }
        await model.applyReview(undoManager: nil)
        XCTAssertEqual(Set(model.pendingAdmin.map(\.settingID)), Set(admin.map(\.id)))
        XCTAssertFalse(model.history.contains { entry in admin.contains { $0.id == entry.settingID } })
        XCTAssertNil(model.errorMessage)
    }

    // MARK: Ask Sammy

    /// The model only sees changes this Mac could make, and its picks open for review, one value
    /// for each setting. Nothing changes until that's confirmed.
    func testAskOpensTheReview() async throws {
        final class Picker: ChangePicking, @unchecked Sendable {
            var options: [String] = []
            var answer: (([String]) -> [Int]) = { _ in [] }
            func pick(for request: String, from options: [String]) async throws -> [Int] {
                self.options = options
                return answer(options)
            }
        }
        preferences["com.apple.dock", "autohide"] = .bool(true)
        await model.refresh()
        let picker = Picker()
        let ask = AskSammy(picker: picker, availability: { .available })
        XCTAssertFalse(ask.canAsk("dock"), "One word is a search")
        XCTAssertFalse(AskSammy(picker: picker, availability: { .notEnabled }).canAsk("make the Dock faster"))

        picker.answer = { options in options.indices.filter { options[$0].hasPrefix("Dock slide-in time") } + [999] }
        ask.ask("make the Dock slide in faster", in: model)
        await ask.waitUntilDone()
        XCTAssertLessThanOrEqual(picker.options.count, SettingFinder.mostOptions)
        XCTAssertEqual(model.review?.changes.map(\.id), ["dock.autohideAnimation"])
        XCTAssertTrue(model.history.isEmpty)
        XCTAssertFalse(model.askable.contains { $0.setting.rating == .risky })

        model.review = nil
        picker.answer = { _ in [] }
        ask.ask("paint my house", in: model)
        await ask.waitUntilDone()
        XCTAssertNil(model.review)
        XCTAssertEqual(ask.state, .nothing("paint my house"))

        // Asking for what's already so says that, not the opposite.
        picker.answer = { options in options.indices.filter { options[$0].hasSuffix("(already so)") }.prefix(1).map(\.self) }
        ask.ask("hide the Dock", in: model)
        await ask.waitUntilDone()
        XCTAssertNil(model.review)
        XCTAssertEqual(ask.state, .already("hide the Dock"))
    }

    // MARK: Profiles

    /// A profile keeps every setting set differently from macOS's own value, and nothing else.
    func testProfileKeepsWhatDiffersFromMacOS() async {
        preferences["com.apple.dock", "show-recents"] = .bool(false)
        preferences["com.apple.dock", "autohide"] = .bool(false)
        await model.refresh()
        let profile = model.currentProfile()
        XCTAssertEqual(profile.settings["dock.showRecents"], .bool(false))
        XCTAssertNil(profile.settings["dock.autohide"], "Written, but the same as macOS's value")
        XCTAssertNil(profile.settings["dock.bounceOnLaunch"], "Never written")
        XCTAssertNotNil(profile.saved)
    }

    /// What still waits for a password is saved the way it was set, not the way the Mac has it.
    func testProfileKeepsWaitingChanges() async throws {
        commands.set(.socketfilterfw, ["--getglobalstate"], "Firewall is disabled. (State = 0)")
        await model.refresh()
        let firewall = try XCTUnwrap(Catalog.setting("security.firewall"))
        XCTAssertNil(model.currentProfile().settings["security.firewall"])
        await model.change(firewall, to: .bool(true), undoManager: nil)
        XCTAssertEqual(model.pendingAdmin.map(\.settingID), ["security.firewall"])
        XCTAssertEqual(model.currentProfile().settings["security.firewall"], .bool(true))
    }

    /// Opening a profile shows only what it would change; unknown settings and ones already
    /// matching are counted and left out.
    func testProfileReviewsOnlyWhatChanges() async throws {
        preferences["com.apple.dock", "show-recents"] = .bool(false)
        await model.refresh()
        let profile = Profile(settings: [
            "dock.showRecents": .bool(false),
            "dock.autohide": .bool(true),
            "dock.autohideAnimation": .int(1),
            "some.futureSetting": .bool(true),
        ], saved: nil, macOS: nil)
        model.reviewProfile(profile, named: "Work Mac")
        let review = try XCTUnwrap(model.review)
        XCTAssertEqual(review.title, "Apply “Work Mac”")
        XCTAssertEqual(Set(review.changes.map(\.id)), ["dock.autohide", "dock.autohideAnimation"])
        XCTAssertEqual(review.changes.first { $0.id == "dock.autohideAnimation" }?.value, .double(1))
        XCTAssertTrue(review.message.contains("1 already matches."), review.message)
        XCTAssertTrue(review.message.contains("1 can't be changed here or isn't in this version of Sammy"), review.message)

        await model.applyReview(undoManager: nil)
        XCTAssertEqual(Set(model.history.map(\.settingID)), ["dock.autohide", "dock.autohideAnimation"])
        XCTAssertEqual(preferences["com.apple.dock", "autohide"], .bool(true))

        // Opened again, there's nothing left to change.
        model.reviewProfile(profile, named: "Work Mac")
        XCTAssertNil(model.review)
        XCTAssertEqual(model.profileNotice?.title, "Nothing to Change")
    }

    /// A file that isn't a profile says so instead of opening the sheet.
    func testOpeningSomethingElseSaysSo() async throws {
        let url = Self.folder.appendingPathComponent("Notes.json")
        try Data(#"{"hello": 1}"#.utf8).write(to: url)
        await model.openProfile(url)
        XCTAssertNil(model.review)
        XCTAssertEqual(model.profileNotice?.message, "Sammy couldn't read “Notes.json” as a saved setup.")
    }

    // MARK: Full Disk Access

    /// Settings that need Full Disk Access are listed until it's turned on, which the next read
    /// notices without quitting Sammy.
    func testFullDiskAccessIsCheckedAgainOnEachRead() async {
        final class Switch: @unchecked Sendable { var isOn = false }
        let access = Switch()
        let files = FakeFiles()
        let services = SammyServices(
            reader: SettingsReader(preferences: preferences, commands: commands, files: files, hasFullDiskAccess: false),
            applier: SettingsApplier(preferences: preferences, files: files, commands: commands),
            history: HistoryFile(url: nil),
            relauncher: FakeRelauncher(),
            admin: admin,
            restarter: restarter,
            isDryRun: false,
            checkFullDiskAccess: { access.isOn }
        )
        let model = SettingsModel(services: services, defaults: defaults)
        await model.refresh()
        let needing = model.needingFullDiskAccess.map(\.id)
        XCTAssertFalse(needing.isEmpty)
        XCTAssertTrue(needing.allSatisfy { Catalog.setting($0)!.needs.contains(.fullDiskAccess) }, "\(needing)")
        XCTAssertNotNil(model.blocker(for: Catalog.setting(needing[0])!))

        access.isOn = true
        await model.refresh()
        XCTAssertTrue(model.needingFullDiskAccess.isEmpty)
    }

    // MARK: Status bar

    /// FileVault and SIP come from their tools, Gatekeeper and the firewall from the list's own
    /// readings, and nothing shows before the first read.
    func testStatusBarReadsEachProtection() async {
        commands.set(.fdesetup, ["status"], "FileVault is Off.")
        commands.set(.csrutil, ["status"], "System Integrity Protection status: enabled.")
        commands.set(.spctl, ["--status"], "assessments enabled")
        commands.set(.socketfilterfw, ["--getglobalstate"], "Firewall is disabled. (State = 0)")
        let files = FakeFiles()
        var reader = SettingsReader(preferences: preferences, commands: commands, files: files, hasFullDiskAccess: true)
        reader.isAdministrator = { false }
        let services = SammyServices(
            reader: reader,
            applier: SettingsApplier(preferences: preferences, files: files, commands: commands),
            history: HistoryFile(url: nil),
            relauncher: FakeRelauncher(),
            admin: admin,
            restarter: restarter,
            isDryRun: false
        )
        let model = SettingsModel(services: services, defaults: defaults)
        XCTAssertTrue(StatusItem.allCases.allSatisfy { model.status(of: $0) == nil })

        await model.refresh()
        XCTAssertEqual(StatusItem.allCases.map { model.status(of: $0) }, [false, true, true, false, true, false])
    }

    /// Show in List opens the setting's category with nothing hiding it, and the setting on top.
    func testShowInListShowsTheSettingFirst() {
        model.selection = .apps
        model.searchText = "dock"
        model.show = .notSuggested
        model.selectedTags = [.developer]
        model.reveal("security.gatekeeper")
        XCTAssertEqual(model.selection, .category(.security))
        XCTAssertEqual(model.show, .everything)
        XCTAssertTrue(model.selectedTags.isEmpty)
        XCTAssertEqual(model.shownCategories.first?.settings.first?.id, "security.gatekeeper")
    }
}
