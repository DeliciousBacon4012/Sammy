import Foundation

/// Reads macOS's list of background items with `sfltool dumpbtm`, which needs no password.
/// It takes a few seconds, so its runner needs a longer timeout than the usual five.
nonisolated struct StartupItemsReader: Sendable {
    var commands: any CommandRunning
    var uid = Int(getuid())

    /// This user's login items, agents, and daemons, and the ones for every user. Nil when the
    /// list can't be read.
    @concurrent
    func read() async -> [StartupItem]? {
        guard let output = await commands.run(.sfltool, ["dumpbtm"]), output.status == 0 else { return nil }
        async let user = commands.run(.launchctl, ["print-disabled", "gui/\(uid)"])
        async let system = commands.run(.launchctl, ["print-disabled", "system"])
        let disabledForUser = Self.disabledLabels(in: await user?.text ?? "")
        let disabledForAll = Self.disabledLabels(in: await system?.text ?? "")
        return Self.parse(output.text, uid: uid, home: NSHomeDirectory()).map { item in
            var item = item
            item.appeared = item.url.flatMap { try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate }
            if let label = item.label {
                item.isDisabledByLaunchd = (item.kind == .daemon ? disabledForAll : disabledForUser).contains(label)
            }
            return item
        }
    }

    /// The labels launchd keeps switched off: `"com.example.agent" => disabled` (or `=> true`
    /// on older macOS) in `launchctl print-disabled`, which needs no password.
    static func disabledLabels(in text: String) -> Set<String> {
        Set(text.split(separator: "\n").compactMap { line -> String? in
            let parts = line.components(separatedBy: "=>").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[1] == "disabled" || parts[1] == "true" else { return nil }
            return parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        })
    }

    /// Picks the startup items out of `dumpbtm`'s records. Apps, developers, Quick Look and
    /// Spotlight plug-ins, and scheduled tasks are left out: they don't start on their own.
    /// The list writes the home folder as "/Users/<uid>", which doesn't exist; `home` replaces it.
    static func parse(_ text: String, uid: Int, home: String) -> [StartupItem] {
        func path(_ value: String?) -> String? {
            guard let value = known(value) else { return nil }
            let fake = "/Users/\(uid)/"
            return value.hasPrefix(fake) ? home + "/" + value.dropFirst(fake.count) : value
        }
        var records: [(uid: Int, fields: [String: String])] = []
        var currentUID: Int?
        var fields: [String: String]?
        func finish() {
            if let fields, let currentUID { records.append((currentUID, fields)) }
            fields = nil
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Records for UID ") {
                finish()
                currentUID = Int(trimmed.dropFirst("Records for UID ".count).prefix { $0 == "-" || $0.isNumber })
            } else if trimmed.hasPrefix("#"), trimmed.hasSuffix(":"), Int(trimmed.dropFirst().dropLast()) != nil {
                // "#3:" alone starts a record; "#1: value" is a line inside one.
                finish()
                fields = [:]
            } else if fields != nil, let colon = trimmed.range(of: ": ") {
                let key = String(trimmed[..<colon.lowerBound])
                if fields?[key] == nil { fields?[key] = String(trimmed[colon.upperBound...]) }
            }
        }
        finish()

        let byIdentifier = Dictionary(records.compactMap { record in record.fields["Identifier"].map { ($0, record.fields) } }, uniquingKeysWith: { first, _ in first })
        return records.compactMap { record -> StartupItem? in
            guard record.uid == uid || record.uid == -2,
                  let type = record.fields["Type"].flatMap(hexValue),
                  let kind: StartupItem.Kind = type & 0x4 != 0 ? .loginItem : type & 0x8 != 0 ? .agent : type & 0x10 != 0 ? .daemon : nil,
                  let identifier = record.fields["Identifier"]
            else { return nil }
            let disposition = record.fields["Disposition"].map(tokens) ?? []
            let name = known(record.fields["Name"]) ?? identifier
            let parent = known(record.fields["Parent Identifier"]).flatMap { byIdentifier[$0] }
            let parentURL = parent.flatMap { location(path($0["URL"]), in: nil) }
            return StartupItem(
                id: "\(record.uid) \(identifier)",
                name: name,
                kind: kind,
                isLegacy: type & 0x10000 != 0,
                developer: known(record.fields["Developer Name"]),
                teamID: known(record.fields["Team Identifier"]),
                isEnabled: disposition.contains("enabled"),
                isAllowed: disposition.contains("allowed"),
                identifier: identifier,
                url: location(path(record.fields["URL"]), in: parentURL),
                executablePath: path(record.fields["Executable Path"]),
                parentName: known(parent?["Name"]),
                parentURL: parentURL,
                isSystemWide: record.uid == -2
            )
        }
    }

    private static func known(_ value: String?) -> String? {
        value.flatMap { $0 == "(null)" || $0.isEmpty ? nil : $0 }
    }

    /// The list gives full paths, paths inside the parent app ("Contents/Library/…"), or URLs.
    private static func location(_ value: String?, in parent: URL?) -> URL? {
        guard let value = known(value) else { return nil }
        if value.hasPrefix("/") { return URL(fileURLWithPath: value) }
        if value.contains("://") { return URL(string: value) }
        return parent?.appendingPathComponent(value)
    }

    /// "legacy agent (0x10008)" is 0x10008.
    private static func hexValue(_ value: String) -> Int? {
        guard let open = value.range(of: "(0x", options: .backwards), let close = value.range(of: ")", options: .backwards) else { return nil }
        return Int(value[open.upperBound..<close.lowerBound], radix: 16)
    }

    /// "[enabled, allowed, notified] (0xb)" is enabled, allowed, and notified.
    private static func tokens(_ value: String) -> Set<String> {
        guard let open = value.firstIndex(of: "["), let close = value.firstIndex(of: "]") else { return [] }
        return Set(value[value.index(after: open)..<close].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }
}
