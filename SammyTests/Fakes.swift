import Foundation
@testable import Sammy

/// Preferences in memory, keyed like the real ones.
final class FakePreferences: PreferencesReading, @unchecked Sendable {
    var values: [PreferenceKey: Value] = [:]
    var counts: [PreferenceKey: Int] = [:]

    func value(for key: PreferenceKey) -> Value? { values[key] }
    func count(for key: PreferenceKey) -> Int? { counts[key] }

    subscript(domain: String, key: String, scope: PreferenceKey.Scope = .user) -> Value? {
        get { values[PreferenceKey(domain: domain, key: key, scope: scope)] }
        set { values[PreferenceKey(domain: domain, key: key, scope: scope)] = newValue }
    }
}

/// Answers each command with prepared output, and remembers what was asked.
final class FakeCommands: CommandRunning, @unchecked Sendable {
    var outputs: [String: CommandOutput] = [:]

    func set(_ tool: Tool, _ arguments: [String], status: Int32 = 0, _ text: String) {
        outputs[([tool.rawValue] + arguments).joined(separator: " ")] = CommandOutput(status: status, text: text)
    }

    func run(_ tool: Tool, _ arguments: [String]) async -> CommandOutput? {
        outputs[([tool.rawValue] + arguments).joined(separator: " ")]
    }
}

final class FakeFiles: FileChecking, @unchecked Sendable {
    var existing: Set<String> = []
    var hidden: [String: Bool] = [:]
    let homePath = "/Users/test"

    func exists(_ path: String) -> Bool { existing.contains(path) }
    func isHidden(_ path: String) -> Bool? { hidden[path] }
}
