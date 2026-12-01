import AppKit

/// Files named for an app that's no longer installed, under the ID they were named with.
nonisolated struct OrphanGroup: Identifiable, Hashable, Sendable {
    /// The app ID the files share, like "org.mozilla.firefox".
    let id: String
    var items: [Leftover]
    /// Why these may not be orphaned after all. Doubtful groups start unticked.
    var doubt: Doubt?
    /// The app's name, when Sammy saw it go.
    var appName: String?

    nonisolated enum Doubt: Hashable, Sendable {
        /// An installed app from the same developer may still use them.
        case sameDeveloper(String)
        /// Only caches and logs, which command-line tools write too.
        case onlyCaches
    }
}

/// An app that left the app folders while Sammy watched, kept so its files can be found by
/// name too, not only by ID, and offered once.
nonisolated struct Departure: Identifiable, Hashable, Codable, Sendable {
    let identity: AppIdentity
    let date: Date
    /// How many files it left when it went.
    var fileCount: Int
    /// Still offered in the menu bar, until reviewed or put off.
    var isNew = true

    var id: String { identity.bundleIDs.first ?? identity.url.path }
}

/// Finds leftovers of deleted apps by their names alone: files and folders named with an app ID
/// that no installed app has, that Launch Services knows no app for, and that isn't Apple's.
/// A launch agent or daemon counts only once the program it starts is gone too.
nonisolated enum OrphanFinder {
    /// IDs that belong to macOS or to frameworks many apps share, never to one deleted app.
    private static let ignoredPrefixes = [
        "com.apple.", "group.com.apple.", "systemgroup.com.apple.", "org.cups.", "com.openssh.",
        "org.sparkle-project.", "com.google.keystone", "com.microsoft.autoupdate", "com.crashlytics",
        "io.fabric.", "com.firebase.", "is.workflow.",
    ]
    /// Endings added to an ID in file names: com.example.app.plist, com.example.app.savedState.
    private static let extensions: Set<String> = ["plist", "savedstate", "binarycookies", "log", "lock"]
    /// Kinds any program writes, not only apps.
    private static let generalKinds: Set<LeftoverLocation.Kind> = [.caches, .logs, .crashReports, .temporary, .webData]

    /// - Parameter isKnownApp: whether macOS knows an app with this exact ID anywhere on disk.
    static func find(
        installed: [AppIdentity],
        locations: [LeftoverLocation] = LeftoverLocation.standard(),
        isKnownApp: (String) -> Bool = LaunchServicesApps.has
    ) -> [OrphanGroup] {
        let installedIDs = installed.flatMap { $0.bundleIDs + $0.appGroups }.map { $0.lowercased() }
        let teams = Dictionary(installed.compactMap { app in app.teamID.map { ($0.lowercased(), app.name) } }) { first, _ in first }
        var vendors: [String: String] = [:]
        for app in installed {
            for id in app.bundleIDs { if let vendor = vendor(of: id.lowercased()) { vendors[vendor] = vendors[vendor] ?? app.name } }
        }

        var groups: [String: OrphanGroup] = [:]
        var known: [String: Bool] = [:]
        // Crash reports are named for the process, not an ID.
        for location in locations where location.kind != .crashReports {
            for url in children(of: location.url) {
                guard let named = appID(in: url.lastPathComponent, kind: location.kind) else { continue }
                let id = named.id.lowercased()
                guard !ignoredPrefixes.contains(where: { id.hasPrefix($0) }) else { continue }
                // Named for an installed app, one of its helpers, or a group it declares
                // ("group.com.example.shared", "ABCDE12345.com.example.shared").
                let forms = [id, "group." + id] + (named.team.map { [$0 + "." + id] } ?? [])
                if installedIDs.contains(where: { installed in
                    forms.contains { $0 == installed || $0.hasPrefix(installed + ".") || installed.hasPrefix($0 + ".") }
                }) { continue }
                // An app macOS knows about outside the app folders, like one on another drive.
                let candidates = prefixes(of: named.id)
                if candidates.contains(where: { candidate in
                    if let answer = known[candidate] { return answer }
                    let answer = isKnownApp(candidate)
                    known[candidate] = answer
                    return answer
                }) { continue }
                if location.kind == .launchAgents || location.kind == .launchDaemons, !programIsGone(url) { continue }

                let key = candidates.last ?? named.id
                let sibling = named.team.flatMap { teams[$0] } ?? vendor(of: id).flatMap { vendors[$0] }
                let item = Leftover(url: url, kind: location.kind, needsAdmin: LeftoverFinder.needsAdmin(url))
                groups[key.lowercased(), default: OrphanGroup(id: key, items: [], doubt: sibling.map { .sameDeveloper($0) })].items.append(item)
            }
        }
        return groups.values
            .map { group in
                var group = group
                if group.doubt == nil, group.items.allSatisfy({ generalKinds.contains($0.kind) }) { group.doubt = .onlyCaches }
                group.items.sort { ($0.kind, $0.url.path) < ($1.kind, $1.url.path) }
                if group.doubt != nil { group.items = group.items.map { var item = $0; item.isPartial = true; return item } }
                return group
            }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    /// Apps that were in the folders and no longer are, under any name: an app updated in place,
    /// moved to another folder, or still known to macOS elsewhere hasn't left.
    static func departures(before: [AppInfo], after: [AppInfo], isKnownApp: (String) -> Bool) -> [AppInfo] {
        let remaining = Set(after.compactMap { $0.bundleID?.lowercased() })
        return before.filter { app in
            guard let id = app.bundleID, !remaining.contains(id.lowercased()) else { return false }
            return !isKnownApp(id)
        }
    }

    /// Adds what departed apps left, found by name as well as ID, ahead of the other groups.
    /// A departed app that's back isn't listed.
    static func merge(_ groups: [OrphanGroup], departed: [AppIdentity], installed: [AppIdentity], locations: [LeftoverLocation]) -> [OrphanGroup] {
        var groups = groups
        var first: [OrphanGroup] = []
        for identity in departed {
            let found = LeftoverFinder.find(for: identity, among: installed, strictness: .enhanced, locations: locations)
            let id = identity.bundleIDs.first ?? identity.name
            // The ID-named group may be under a shorter form of the ID.
            let keys = Set(prefixes(of: id).map { $0.lowercased() })
            var group = groups.firstIndex { keys.contains($0.id.lowercased()) }.map { groups.remove(at: $0) }
                ?? OrphanGroup(id: id, items: [])
            let known = Set(group.items.map(\.url))
            group.items += found.filter { !known.contains($0.url) }
            guard !group.items.isEmpty else { continue }
            // Each file shows once, under the app it's known to be from.
            let taken = Set(group.items.map(\.url))
            groups = groups.compactMap { other in
                var other = other
                other.items.removeAll { taken.contains($0.url) }
                return other.items.isEmpty ? nil : other
            }
            // Listed under the app's own ID and name. The user removed the app, so nothing about these is in doubt.
            let items = group.items
                .map { var item = $0; item.isPartial = false; return item }
                .sorted { ($0.kind, $0.url.path) < ($1.kind, $1.url.path) }
            first.append(OrphanGroup(id: id, items: items, doubt: nil, appName: identity.name))
        }
        return first + groups
    }

    /// The app ID a file is named with, or nil when the name isn't one: at least three
    /// dot-separated parts of letters, digits, "-", and "_", starting with a plain word like
    /// "com". Names may start with a team ID ("ABCDE12345.com.example.shared") or "group.".
    static func appID(in fileName: String, kind: LeftoverLocation.Kind) -> (id: String, team: String?)? {
        var parts = fileName.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if let last = parts.last, extensions.contains(last.lowercased()) { parts.removeLast() }
        // ByHost preferences end in the Mac's hardware UUID.
        if let last = parts.last, UUID(uuidString: last) != nil { parts.removeLast() }
        var team: String?
        if parts.count > 1, let first = parts.first, first.count == 10, first.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) {
            team = first.lowercased()
            parts.removeFirst()
        }
        if let first = parts.first, first == "group" || first == "groups" { parts.removeFirst() }
        // "ABCDE12345.Office" is a team's shared folder with a one-word name.
        if team != nil, parts.count == 1 { return isWord(parts[0]) ? (fileName, team) : nil }
        guard parts.count >= 3, parts.allSatisfy(isWord),
              let first = parts.first, (2...15).contains(first.count), first.allSatisfy({ $0.isASCII && $0.isLetter })
        else { return nil }
        return (parts.joined(separator: "."), team)
    }

    /// "com.example.app.helper" and "com.example.app": an ID and its shorter forms, down to three parts.
    private static func prefixes(of id: String) -> [String] {
        let parts = id.split(separator: ".").map(String.init)
        guard parts.count >= 3 else { return [id] }
        return (3...parts.count).reversed().map { parts.prefix($0).joined(separator: ".") }
    }

    /// The developer's part of an ID: "com.example" in "com.example.app".
    private static func vendor(of id: String) -> String? {
        let parts = id.split(separator: ".")
        guard parts.count >= 3 else { return nil }
        let vendor = parts.prefix(2).joined(separator: ".")
        // Too common to say anything about who made an app.
        return ["com.github", "io.github", "org.mozilla.firefox"].contains(vendor) ? nil : vendor
    }

    private static func isWord(_ part: String) -> Bool {
        !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    /// Whether the program a launch item starts is missing. Unreadable items count as present,
    /// so nothing still running is ever offered.
    private static func programIsGone(_ url: URL) -> Bool {
        guard let plist = NSDictionary(contentsOf: url) as? [String: Any] else { return false }
        let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first
        guard let program, program.hasPrefix("/") else { return false }
        return !FileManager.default.fileExists(atPath: program)
    }

    private static func children(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    }
}

/// Apps Launch Services knows by ID, wherever they are. Apps sitting in the Trash don't count.
nonisolated enum LaunchServicesApps {
    static func has(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID).contains { url in
            !url.path.contains("/.Trash/") && FileManager.default.fileExists(atPath: url.path)
        }
    }
}
