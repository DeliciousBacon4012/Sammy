import XCTest
@testable import Sammy

@MainActor
final class TracesModelTests: XCTestCase {
    /// A marked password goes when its time is up. Anything copied since, or not marked, stays.
    func testClearsCopiedPasswords() throws {
        let suite = FileManager.default.temporaryDirectory.appendingPathComponent("SammyClipboard-\(UUID().uuidString)").path
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var change = 1, types = ["public.utf8-plain-text"], clears = 0
        let board = ClipboardGuard.Board(changeCount: { change }, types: { types }, clear: { clears += 1; change += 1; types = [] })
        let clipboard = ClipboardGuard(board: board, defaults: defaults)
        XCTAssertEqual(clipboard.delay, .never, "Off until chosen")
        let start = Date.now
        func copy(_ new: [String]) { change += 1; types = new }

        copy(["org.nspasteboard.ConcealedType"])
        clipboard.check(now: start)
        clipboard.check(now: start.addingTimeInterval(600))
        XCTAssertEqual(clears, 0)

        clipboard.delay = .minute
        clipboard.check(now: start)
        clipboard.check(now: start.addingTimeInterval(59))
        XCTAssertEqual(clears, 0)
        clipboard.check(now: start.addingTimeInterval(60))
        XCTAssertEqual(clears, 1)
        clipboard.check(now: start.addingTimeInterval(200))
        XCTAssertEqual(clears, 1, "Once")

        copy(["org.nspasteboard.ConcealedType", "public.utf8-plain-text"])
        clipboard.check(now: start)
        copy(["public.utf8-plain-text"])
        clipboard.check(now: start.addingTimeInterval(90))
        clipboard.check(now: start.addingTimeInterval(300))
        XCTAssertEqual(clears, 1, "What was copied since stays")
        XCTAssertEqual(ClipboardGuard(board: board, defaults: defaults).delay, .minute)
    }

    /// The schedule waits its turn and leaves Finder alone; Wipe Now clears everything checked;
    /// the choices are kept between launches.
    func testScheduleWipeNowAndChoices() async throws {
        let suite = FileManager.default.temporaryDirectory.appendingPathComponent("SammyTracesDefaults-\(UUID().uuidString)").path
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = FakePreferences()
        preferences["com.apple.finder", "FXRecentFolders"] = .strings(["Taxes"])
        let relauncher = FakeRelauncher()
        let clears = ClearCounter()
        let wiper = TraceWiper(preferences: preferences, relauncher: relauncher, downloadLog: URL(fileURLWithPath: "/nonexistent/log"), clearClipboard: { clears.value += 1 }, home: URL(fileURLWithPath: "/nonexistent"), commands: FakeCommands(), isDryRun: false)
        let model = TracesModel(wiper: wiper, defaults: defaults)
        XCTAssertEqual(model.included, [.downloads, .finderRecents, .clipboard], "Everything Sammy can clear, at first")
        await model.read()
        XCTAssertEqual(model.counts[.finderRecents], 1)
        XCTAssertEqual(model.total, 1)

        await model.wipeIfDue()
        XCTAssertEqual(clears.value, 0, "Never means never")

        model.schedule = .daily
        let start = Date.now
        await model.wipeIfDue(now: start)
        XCTAssertEqual(clears.value, 1)
        XCTAssertTrue(relauncher.relaunched.isEmpty, "A schedule never restarts Finder")
        XCTAssertEqual(model.counts[.finderRecents], 1)
        await model.wipeIfDue(now: start.addingTimeInterval(60 * 60))
        XCTAssertEqual(clears.value, 1, "Not again within the day")
        await model.wipeIfDue(now: start.addingTimeInterval(25 * 60 * 60))
        XCTAssertEqual(clears.value, 2)

        await model.wipe()
        XCTAssertEqual(relauncher.relaunched, [[.finder]])
        XCTAssertEqual(model.counts[.finderRecents], 0)
        XCTAssertEqual(model.total, 0)

        model.included.remove(.clipboard)
        let again = TracesModel(wiper: wiper, defaults: defaults)
        XCTAssertEqual(again.included, [.downloads, .finderRecents])
        XCTAssertEqual(again.schedule, .daily)
        XCTAssertNotNil(again.lastWiped)
    }
}

@MainActor
private final class ClearCounter {
    var value = 0
}
