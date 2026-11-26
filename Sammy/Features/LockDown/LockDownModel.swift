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
    private(set) var isRunning = false
    private(set) var lastRun: Date?
    /// The steps that didn't work last time.
    private(set) var failed: Set<LockDownStep> = []

    @ObservationIgnored private let actor: any LockDownActing
    @ObservationIgnored private let defaults: UserDefaults

    private enum Keys {
        static let steps = "lockDown.steps"
        static let apps = "lockDown.apps"
    }

    init(actor: any LockDownActing, defaults: UserDefaults = .standard) {
        self.actor = actor
        self.defaults = defaults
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

    func add(_ bundleID: String) {
        guard AdminCommand.isBundleID(bundleID), !apps.contains(bundleID), bundleID != Bundle.main.bundleIdentifier else { return }
        apps.append(bundleID)
    }

    func remove(_ bundleID: String) {
        apps.removeAll { $0 == bundleID }
    }
}
