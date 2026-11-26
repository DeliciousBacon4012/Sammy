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

final class FakeShortcuts: ShortcutRegistering {
    var registered: [GlobalShortcutChoice] = []
    var refuses: Set<GlobalShortcutChoice> = []
    var action: (@MainActor () -> Void)?
    func register(_ choice: GlobalShortcutChoice, action: @escaping @MainActor () -> Void) -> Bool {
        registered.append(choice)
        self.action = action
        return !refuses.contains(choice)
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

    /// The shortcut is off at first, registers at launch and on each change, says when another
    /// app has it, persists, and runs Lock Down when pressed.
    func testShortcut() async throws {
        let fake = FakeLockDown()
        let shortcuts = FakeShortcuts()
        let model = LockDownModel(actor: fake, shortcuts: shortcuts, defaults: defaults)
        XCTAssertEqual(model.shortcut, .none)
        model.registerShortcut()
        XCTAssertEqual(shortcuts.registered, [GlobalShortcutChoice.none])

        shortcuts.refuses = [.controlOptionCommandK]
        model.shortcut = .controlOptionCommandK
        XCTAssertTrue(model.shortcutTaken)
        model.shortcut = .controlOptionCommandL
        XCTAssertFalse(model.shortcutTaken)
        XCTAssertEqual(GlobalShortcutChoice.controlOptionCommandL.symbols, "⌃⌥⌘L")
        XCTAssertEqual(LockDownModel(actor: fake, defaults: defaults).shortcut, .controlOptionCommandL)

        shortcuts.action?()
        for _ in 0..<50 where fake.ran.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(fake.ran, [.clearClipboard, .lockScreen])
    }
}
