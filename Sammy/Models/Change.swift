import Foundation

/// A preferences value exactly as macOS stored it, whatever its type (the Dock's apps are a list
/// of dictionaries), so an undo can put it back as it was.
nonisolated struct StoredValue: Hashable, Sendable, Codable {
    let data: Data

    init?(propertyList: Any) {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: ["v": propertyList], format: .binary, options: 0) else { return nil }
        self.data = data
    }

    init(_ value: Value) {
        // A Value is always a property list, so this can't fail.
        self.init(propertyList: value.propertyList)!
    }

    var propertyList: Any? {
        (try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])?["v"]
    }

    var value: Value? {
        propertyList.flatMap(Value.init(propertyList:))
    }
}

nonisolated extension Value {
    /// The form CFPreferences stores.
    var propertyList: Any {
        switch self {
        case .bool(let value): NSNumber(value: value)
        case .int(let value): NSNumber(value: value)
        case .double(let value): NSNumber(value: value)
        case .string(let value): value
        case .strings(let value): value
        }
    }
}

/// One small change a setting makes on the Mac. A setting's change is a list of these.
nonisolated enum Edit: Hashable, Sendable {
    case set(PreferenceKey, Value)
    case remove(PreferenceKey)
    /// Shows or hides a file or folder in Finder.
    case hide(path: String, Bool)
    /// Made if missing. Undo leaves it, with whatever was saved in it.
    case createFolder(String)
}

/// How to put one edit back.
nonisolated enum Restore: Hashable, Sendable, Codable {
    /// The value before, or nil when it wasn't set.
    case preference(PreferenceKey, StoredValue?)
    case hidden(path: String, Bool)
    /// Puts back something only root can change, after an administrator password.
    case admin(AdminCommand)

    var needsAdmin: Bool {
        if case .admin = self { true } else { false }
    }
}

/// One change in the history, with everything needed to undo it, kept across launches.
nonisolated struct HistoryEntry: Identifiable, Hashable, Sendable, Codable {
    var id = UUID()
    let settingID: String
    /// What it was changed to, in the control's stored form; nil for an action. Redo applies it again.
    let value: Value?
    /// What it was changed to, in words, for the history list.
    let summary: String
    var date = Date.now
    let restores: [Restore]
}
