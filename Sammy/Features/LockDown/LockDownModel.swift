import Foundation
import Observation

/// Lock Down: the steps picked, the apps to quit, and running them in order, from the menu bar,
/// the screen, or the shortcut.
@Observable
final class LockDownModel {
    var steps: Set<LockDownStep> {
        didSet { defaults.set(steps.map(\.rawValue).sorted(), forKey: Keys.steps) }
    }
    /// Bundle IDs of the apps to quit.
    var apps: [String] {
        didSet { defaults.set(apps, forKey: Keys.apps) }
    }
    /// The shortcut that runs Lock Down from any app.
    var shortcut: GlobalShortcutChoice {
        didSet {
            defaults.set(shortcut.rawValue, forKey: Keys.shortcut)
            registerShortcut()
        }
    }
    /// macOS refused the shortcut, usually because another app has it.
    private(set) var shortcutTaken = false
    private(set) var isRunning = false
    private(set) var lastRun: Date?
    /// The steps that didn't work last time.
    private(set) var failed: Set<LockDownStep> = []

    @ObservationIgnored private let actor: any LockDownActing
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let shortcuts: (any ShortcutRegistering)?

    private enum Keys {
        static let steps = "lockDown.steps"
        static let apps = "lockDown.apps"
        static let shortcut = "lockDown.shortcut"
    }

    init(actor: any LockDownActing, shortcuts: (any ShortcutRegistering)? = nil, defaults: UserDefaults = .standard) {
        self.actor = actor
        self.shortcuts = shortcuts
        self.defaults = defaults
        shortcut = defaults.string(forKey: Keys.shortcut).flatMap(GlobalShortcutChoice.init(rawValue:)) ?? .none
        steps = defaults.stringArray(forKey: Keys.steps).map { Set($0.compactMap(LockDownStep.init(rawValue:))) } ?? LockDownStep.standard
        apps = defaults.stringArray(forKey: Keys.apps) ?? []
    }

    /// Runs the picked steps in order. Quitting apps is skipped when none are picked.
    func lockDown() async {
        guard !isRunning else { return }
        isRunning = true
        var failures: Set<LockDownStep> = []
        for step in LockDownStep.allCases where steps.contains(step) {
            if step == .quitApps, apps.isEmpty { continue }
            if await !actor.run(step, quitting: apps) { failures.insert(step) }
        }
        failed = failures
        lastRun = .now
        isRunning = false
    }

    /// Registers the saved shortcut; called once at launch, and again when it changes.
    func registerShortcut() {
        guard let shortcuts else { return }
        shortcutTaken = !shortcuts.register(shortcut) { [weak self] in
            Task { await self?.lockDown() }
        }
    }

    func add(_ bundleID: String) {
        guard AdminCommand.isBundleID(bundleID), !apps.contains(bundleID), bundleID != Bundle.main.bundleIdentifier else { return }
        apps.append(bundleID)
    }

    func remove(_ bundleID: String) {
        apps.removeAll { $0 == bundleID }
    }
}
