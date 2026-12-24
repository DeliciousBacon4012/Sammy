import Foundation
import OSLog

/// Reads preferences. The live one asks macOS; tests use one in memory.
nonisolated protocol PreferencesReading: Sendable {
    func value(for key: PreferenceKey) -> Value?
    /// How many items an array setting holds, like the Dock's apps.
    func count(for key: PreferenceKey) -> Int?
    /// Whether there's a place to keep the domain's settings yet.
    func hasHome(for domain: String) -> Bool
}

/// Reads and changes preferences, and takes exact copies for undo.
nonisolated protocol PreferencesStore: PreferencesReading {
    /// The value exactly as stored, or nil when it isn't set.
    func stored(for key: PreferenceKey) -> StoredValue?
    func write(_ value: Value, for key: PreferenceKey) throws
    /// Puts back a copy from `stored(for:)`. Nil removes the key, back to macOS's own value.
    func restore(_ stored: StoredValue?, for key: PreferenceKey) throws
}

nonisolated enum ApplyError: LocalizedError, Equatable {
    case needsAdmin
    case couldNotWrite(String)
    case notSupportedYet
    case invalidValue

    var errorDescription: String? {
        switch self {
        case .needsAdmin: String(localized: "This needs an administrator password.")
        case .couldNotWrite(let domain): String(localized: "macOS didn't save the change to \(domain).")
        case .notSupportedYet: String(localized: "Sammy can't change this yet.")
        case .invalidValue: String(localized: "That value doesn't fit this setting.")
        }
    }
}

/// macOS's preferences, through CFPreferences, plus the system files under /Library/Preferences,
/// which any user can read but only an admin can change.
nonisolated struct SystemPreferences: PreferencesStore {
    func hasHome(for domain: String) -> Bool {
        guard Self.containerApps.contains(domain) else { return true }
        return FileManager.default.fileExists(atPath: URL(fileURLWithPath: Self.fileDomain(for: domain)).deletingLastPathComponent().path)
    }

    func value(for key: PreferenceKey) -> Value? {
        propertyList(for: key).flatMap(Value.init(propertyList:))
    }

    func count(for key: PreferenceKey) -> Int? {
        (propertyList(for: key) as? [Any])?.count
    }

    func stored(for key: PreferenceKey) -> StoredValue? {
        propertyList(for: key).flatMap(StoredValue.init(propertyList:))
    }

    func write(_ value: Value, for key: PreferenceKey) throws {
        try set(value.propertyList, for: key)
    }

    func restore(_ stored: StoredValue?, for key: PreferenceKey) throws {
        try set(stored?.propertyList, for: key)
    }

    private func set(_ propertyList: Any?, for key: PreferenceKey) throws {
        guard key.scope != .system else { throw ApplyError.needsAdmin }
        let (domain, host) = Self.location(of: key)
        CFPreferencesSetValue(key.key as CFString, propertyList as CFPropertyList?, domain, kCFPreferencesCurrentUser, host)
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, host) else {
            throw ApplyError.couldNotWrite(key.domain)
        }
    }

    private func propertyList(for key: PreferenceKey) -> Any? {
        switch key.scope {
        case .user, .currentHost:
            let (domain, host) = Self.location(of: key)
            // Another app may have just changed it; this makes sure the read isn't stale.
            CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, host)
            return CFPreferencesCopyValue(key.key as CFString, domain, kCFPreferencesCurrentUser, host)
        case .system:
            guard let data = FileManager.default.contents(atPath: key.domain + ".plist"),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { return nil }
            return plist[key.key]
        }
    }

    private static func location(of key: PreferenceKey) -> (domain: CFString, host: CFString) {
        let domain = key.domain == PreferenceKey.globalDomain ? kCFPreferencesAnyApplication : fileDomain(for: key.domain) as CFString
        return (domain, key.scope == .currentHost ? kCFPreferencesCurrentHost : kCFPreferencesAnyHost)
    }

    /// Sandboxed apps read their preferences from their container. The plain domain would reach
    /// ~/Library/Preferences, a file they no longer read, so these go to the container's file,
    /// which takes Full Disk Access.
    static let containerApps: Set<String> = ["com.apple.Safari", "com.apple.TextEdit"]

    static func fileDomain(for domain: String, home: String = NSHomeDirectory()) -> String {
        guard containerApps.contains(domain) else { return domain }
        return "\(home)/Library/Containers/\(domain)/Data/Library/Preferences/\(domain)"
    }
}

/// For `-SammyDryRun 1`: reads the Mac's real preferences, but keeps every change in memory and
/// logs it, so the app behaves as if it changed something while the Mac stays as it is.
nonisolated final class DryRunPreferences: PreferencesStore, @unchecked Sendable {
    private let base = SystemPreferences()
    private let lock = NSLock()
    /// A key written in this run: its value, or nil when it was removed.
    private var overlay: [PreferenceKey: StoredValue?] = [:]

    func hasHome(for domain: String) -> Bool { base.hasHome(for: domain) }

    func value(for key: PreferenceKey) -> Value? {
        guard let written = written(key) else { return base.value(for: key) }
        return written?.value
    }

    func count(for key: PreferenceKey) -> Int? {
        guard let written = written(key) else { return base.count(for: key) }
        return (written?.propertyList as? [Any])?.count
    }

    func stored(for key: PreferenceKey) -> StoredValue? {
        guard let written = written(key) else { return base.stored(for: key) }
        return written
    }

    func write(_ value: Value, for key: PreferenceKey) throws {
        guard key.scope != .system else { throw ApplyError.needsAdmin }
        Log.apply.info("Dry run: would set \(key.domain, privacy: .public) \(key.key, privacy: .public) to \(String(describing: value), privacy: .public)")
        lock.withLock { overlay[key] = .some(StoredValue(value)) }
    }

    func restore(_ stored: StoredValue?, for key: PreferenceKey) throws {
        guard key.scope != .system else { throw ApplyError.needsAdmin }
        Log.apply.info("Dry run: would put back \(key.domain, privacy: .public) \(key.key, privacy: .public)")
        lock.withLock { overlay[key] = .some(stored) }
    }

    private func written(_ key: PreferenceKey) -> StoredValue?? {
        lock.withLock { overlay[key] }
    }
}
