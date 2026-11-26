import XCTest
@testable import Sammy

final class FakeLockDown: LockDownActing, @unchecked Sendable {
    var ran: [LockDownStep] = []
    var quit: [String] = []
    var failing: Set<LockDownStep> = []
    func run(_ step: LockDownStep, quitting apps: [String]) async -> Bool {
        ran.append(step)
        if step == .quitApps { quit = apps }
        return !failing.contains(step)
    }
}

@MainActor
final class LockDownTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        // A suite named by a file path keeps test defaults out of ~/Library/Preferences.
        suite = FileManager.default.temporaryDirectory.appendingPathComponent("SammyLockDown-\(UUID().uuidString)").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    /// Steps run in order with the screen last, quitting is skipped with no apps, failures are
    /// kept, and the picks persist.
    func testRunsPickedStepsInOrder() async {
        let fake = FakeLockDown()
        let model = LockDownModel(actor: fake, defaults: defaults)
        XCTAssertEqual(model.steps, [.clearClipboard, .lockScreen])

        model.steps = Set(LockDownStep.allCases)
        await model.lockDown()
        XCTAssertEqual(fake.ran, [.ejectDisks, .clearClipboard, .turnOffWiFi, .turnOffBluetooth, .lockScreen])

        fake.ran = []
        fake.failing = [.ejectDisks]
        model.add("com.apple.Safari")
        model.add("com.apple.Safari")
        model.add("not a bundle id")
        model.add(Bundle.main.bundleIdentifier ?? "")
        await model.lockDown()
        XCTAssertEqual(fake.ran.first, .quitApps)
        XCTAssertEqual(fake.quit, ["com.apple.Safari"])
        XCTAssertEqual(fake.ran.last, .lockScreen)
        XCTAssertEqual(model.failed, [.ejectDisks])
        XCTAssertNotNil(model.lastRun)

        let again = LockDownModel(actor: fake, defaults: defaults)
        XCTAssertEqual(again.steps, Set(LockDownStep.allCases))
        XCTAssertEqual(again.apps, ["com.apple.Safari"])
    }

    /// Only drives that come off are ejected: never the startup disk or an internal volume.
    func testPicksDisksToEject() {
        XCTAssertFalse(LiveLockDown.shouldEject(isRoot: true, isInternal: true, isEjectable: false, isRemovable: false, isLocal: true))
        XCTAssertFalse(LiveLockDown.shouldEject(isRoot: false, isInternal: true, isEjectable: false, isRemovable: false, isLocal: true))
        XCTAssertTrue(LiveLockDown.shouldEject(isRoot: false, isInternal: false, isEjectable: true, isRemovable: true, isLocal: true))
        XCTAssertTrue(LiveLockDown.shouldEject(isRoot: false, isInternal: false, isEjectable: true, isRemovable: false, isLocal: true))
        XCTAssertTrue(LiveLockDown.shouldEject(isRoot: false, isInternal: false, isEjectable: false, isRemovable: false, isLocal: false))
    }
}
