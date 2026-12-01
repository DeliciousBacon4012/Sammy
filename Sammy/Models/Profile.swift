import Foundation

/// A saved setup: settings by ID and the value each should have, to apply on another Mac. Kept
/// as plain JSON that reads well:
/// `{"format": "Sammy profile", "version": 1, "saved": "…", "macOS": "27.2", "settings": {"dock.autohide": true}}`
nonisolated struct Profile: Equatable, Sendable {
    var settings: [String: Value]
    var saved: Date?
    var macOS: String?

    enum Failure: Error { case notAProfile, newerVersion }

    static let format = "Sammy profile"
    static let version = 1

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(File(format: Self.format, version: Self.version, saved: saved, macOS: macOS, settings: settings.mapValues(Plain.init)))
    }

    static func read(_ data: Data) throws -> Profile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(File.self, from: data), file.format == format else { throw Failure.notAProfile }
        guard file.version <= version else { throw Failure.newerVersion }
        return Profile(settings: file.settings.mapValues(\.value), saved: file.saved, macOS: file.macOS)
    }

    private struct File: Codable {
        let format: String
        let version: Int
        let saved: Date?
        let macOS: String?
        let settings: [String: Plain]
    }

    /// A value as JSON writes it on its own: true, 2, 0.25, "text", or ["a", "b"].
    private struct Plain: Codable {
        let value: Value

        init(_ value: Value) { self.value = value }

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let bool = try? container.decode(Bool.self) {
                value = .bool(bool)
            } else if let int = try? container.decode(Int.self) {
                value = .int(int)
            } else if let double = try? container.decode(Double.self) {
                value = .double(double)
            } else if let string = try? container.decode(String.self) {
                value = .string(string)
            } else {
                value = .strings(try container.decode([String].self))
            }
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch value {
            case .bool(let bool): try container.encode(bool)
            case .int(let int): try container.encode(int)
            case .double(let double): try container.encode(double)
            case .string(let string): try container.encode(string)
            case .strings(let strings): try container.encode(strings)
            }
        }
    }
}

nonisolated extension Value {
    /// The same number in the type `setting` stores, since JSON writes 2.0 as 2.
    func shaped(like setting: Setting) -> Value {
        switch (self, setting.suggested ?? setting.macDefault) {
        case (.int(let int), .double?): .double(Double(int))
        case (.double(let double), .int?) where double.rounded() == double: .int(Int(double))
        default: self
        }
    }
}
