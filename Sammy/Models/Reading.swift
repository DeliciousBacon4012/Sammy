import Foundation

/// What a setting is set to on this Mac right now.
nonisolated enum Reading: Hashable, Sendable {
    /// The current value. `isDefault` means it's the same as macOS's own, whether or not it
    /// was ever written down.
    case value(Value, isDefault: Bool)
    /// Nothing has been set, and macOS's own value isn't known.
    case notSet
    /// For one-time actions: whether what it does is already the case.
    case action(done: Bool)
    case unknown(Unreadable)

    var value: Value? {
        if case .value(let value, _) = self { value } else { nil }
    }
}

nonisolated enum Unreadable: Hashable, Sendable {
    /// Sammy needs Full Disk Access to see it.
    case needsFullDiskAccess
    /// The app keeps its settings in its own container, which macOS makes when it first opens.
    case neverOpened(RelaunchedApp)
    /// Not on this Mac, like Wi-Fi DNS on a Mac without Wi-Fi.
    case unavailable
    case failed
}

nonisolated extension Value {
    /// Converts what the preferences system returns. Dictionaries and mixed arrays aren't
    /// settings Sammy shows, so they give nil.
    init?(propertyList: Any) {
        if let number = propertyList as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else if CFNumberIsFloatType(number) {
                self = .double(number.doubleValue)
            } else {
                self = .int(number.intValue)
            }
        } else if let string = propertyList as? String {
            self = .string(string)
        } else if let strings = propertyList as? [String] {
            self = .strings(strings)
        } else {
            return nil
        }
    }

    /// Equal the way macOS treats them: a switch stored as 0 or 1, a whole number stored as a
    /// decimal, or the other way around.
    func matches(_ other: Value) -> Bool {
        if let a = number, let b = other.number {
            return abs(a - b) < 0.0005
        }
        return self == other
    }

    var number: Double? {
        switch self {
        case .bool(let value): value ? 1 : 0
        case .int(let value): Double(value)
        case .double(let value): value
        case .string, .strings: nil
        }
    }
}
