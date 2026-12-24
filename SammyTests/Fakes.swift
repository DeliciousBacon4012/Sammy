import Foundation
@testable import Sammy

/// Preferences in memory, keyed like the real ones, writable, and able to fail on purpose.
final class FakePreferences: PreferencesStore, @unchecked Sendable {
    var storage: [PreferenceKey: StoredValue] = [:]
    /// Writes to these domains fail, to test rolling back.
    var failingDomains: Set<String> = []
    /// Writes to these keys seem to work but don't stick, like a key macOS no longer reads.
    var ignoredKeys: Set<PreferenceKey> = []

    /// Apps never opened on this Mac, by domain.
    var neverOpened: Set<String> = []

    func hasHome(for domain: String) -> Bool { !neverOpened.contains(domain) }
    func value(for key: PreferenceKey) -> Value? { storage[key]?.value }
    func count(for key: PreferenceKey) -> Int? { (storage[key]?.propertyList as? [Any])?.count }
    func stored(for key: PreferenceKey) -> StoredValue? { storage[key] }

    func write(_ value: Value, for key: PreferenceKey) throws {
        if failingDomains.contains(key.domain) { throw ApplyError.couldNotWrite(key.domain) }
        if ignoredKeys.contains(key) { return }
        storage[key] = StoredValue(value)
    }

    func restore(_ stored: StoredValue?, for key: PreferenceKey) throws {
        storage[key] = stored
    }

    subscript(domain: String, key: String, scope: PreferenceKey.Scope = .user) -> Value? {
        get { storage[PreferenceKey(domain: domain, key: key, scope: scope)]?.value }
        set { storage[PreferenceKey(domain: domain, key: key, scope: scope)] = newValue.map(StoredValue.init) }
    }
}

/// Answers each command with prepared output, and remembers what was asked.
final class FakeCommands: CommandRunning, @unchecked Sendable {
    var outputs: [String: CommandOutput] = [:]
    /// Every run, in order, as the tool's arguments.
    var runs: [[String]] { lock.withLock { recorded } }
    private var recorded: [[String]] = []
    private let lock = NSLock()

    func set(_ tool: Tool, _ arguments: [String], status: Int32 = 0, _ text: String) {
        outputs[([tool.rawValue] + arguments).joined(separator: " ")] = CommandOutput(status: status, text: text)
    }

    func run(_ tool: Tool, _ arguments: [String]) async -> CommandOutput? {
        lock.withLock {
            recorded.append(arguments)
            return outputs[([tool.rawValue] + arguments).joined(separator: " ")]
        }
    }
}

final class FakeFiles: FileStore, @unchecked Sendable {
    var existing: Set<String> = []
    var hidden: [String: Bool] = [:]
    let homePath = "/Users/test"

    func exists(_ path: String) -> Bool { existing.contains(path) }
    func isHidden(_ path: String) -> Bool? { hidden[path] }
    func setHidden(_ hidden: Bool, path: String) throws { self.hidden[path] = hidden }
    func createFolder(_ path: String) throws { existing.insert(path) }
}

/// Stands in for the administrator password dialog: no prompt, just the answer a test wants.
final class FakeAdminRunner: AdminRunning, @unchecked Sendable {
    enum Answer { case worked, canceled, results([Bool]) }
    var answer: Answer = .worked
    var calls: [(steps: [[AdminCommand]], prompt: String)] = []
    /// Runs as the password is accepted, so a test can change what the fake Mac reads afterwards.
    var onRun: (([[AdminCommand]]) -> Void)?

    func run(_ steps: [[AdminCommand]], prompt: String) async throws -> [Bool] {
        calls.append((steps, prompt))
        if case .worked = answer { onRun?(steps) }
        switch answer {
        case .worked: return Array(repeating: true, count: steps.count)
        case .canceled: throw AdminError.canceled
        case .results(let results): return results
        }
    }
}

final class FakeRestarter: MacRestarting, @unchecked Sendable {
    var restarts = 0
    var accepts = true
    func restart() async -> Bool { restarts += 1; return accepts }
}

final class FakeRelauncher: AppRelaunching, @unchecked Sendable {
    var relaunched: [Set<RelaunchedApp>] = []
    func relaunch(_ processes: Set<RelaunchedApp>) async { relaunched.append(processes) }
}

/// A Trash that's a plain folder, so tests never touch the real one.
final class FakeTrash: Trashing, @unchecked Sendable {
    let folder: URL
    /// Paths that refuse to move, as macOS does with files it protects.
    var refused: Set<String> = []

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func trash(_ url: URL) throws -> URL {
        if refused.contains(url.path) { throw CocoaError(.fileWriteNoPermission) }
        var taken: Set<String> = []
        let destination = URL(fileURLWithPath: AppsModel.trashDestination(for: url.lastPathComponent, in: folder, taken: &taken))
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }

    func putBack(_ trashed: URL, to original: URL) throws {
        try FileManager.default.moveItem(at: trashed, to: original)
    }

    func erase(_ trashed: URL) throws {
        try FileManager.default.removeItem(at: trashed)
    }
}

final class FakeRunningApps: RunningApps, @unchecked Sendable {
    var running: Set<String> = []
    var quits = true
    var quitRequests: [String] = []

    func isRunning(_ bundleID: String) async -> Bool { running.contains(bundleID) }

    func quit(_ bundleID: String) async -> Bool {
        quitRequests.append(bundleID)
        if quits { running.remove(bundleID) }
        return quits
    }
}

/// Never watches anything; tests say when the folders changed by calling `appsChanged()`.
final class FakeWatcher: AppWatching {
    private(set) var folders: [URL] = []
    func start(_ folders: [URL], onChange: @escaping @MainActor () -> Void) { self.folders = folders }
    func stop() { folders = [] }
}

final class FakeNotifier: LeftoverNotifying, @unchecked Sendable {
    private(set) var notices: [String] = []
    func leftovers(of appName: String, count: Int) async { notices.append("\(appName): \(count)") }
}
