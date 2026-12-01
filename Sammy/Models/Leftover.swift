import Foundation
import Security

/// How hard to look for an app's leftovers.
nonisolated enum Strictness: String, CaseIterable, Identifiable, Sendable {
    /// Only files named with the app's IDs or its declared app groups.
    case strict
    /// Also folders named like the app, and group containers under a team ID no other app shares.
    case enhanced
    /// Also names that only contain the app's name or ID. These start unticked.
    case deep

    var id: String { rawValue }

    var title: String {
        switch self {
        case .strict: String(localized: "Strict")
        case .enhanced: String(localized: "Enhanced")
        case .deep: String(localized: "Deep")
        }
    }

    var detail: String {
        switch self {
        case .strict: String(localized: "Only files named with the app's ID.")
        case .enhanced: String(localized: "Also folders named like the app. Right for most apps.")
        case .deep: String(localized: "Also names that only contain the app's name. Check each one before removing.")
        }
    }
}

/// A folder where apps leave files behind.
nonisolated struct LeftoverLocation: Hashable, Sendable {
    enum Kind: Int, Comparable, Sendable {
        case app, support, preferences, caches, containers, groupContainers, savedState, webData,
             logs, crashReports, launchAgents, launchDaemons, helpers, scripts, temporary, file

        var title: String {
            switch self {
            case .app: String(localized: "The App")
            case .support: String(localized: "Application Support")
            case .preferences: String(localized: "Preferences")
            case .caches: String(localized: "Caches")
            case .containers: String(localized: "Container")
            case .groupContainers: String(localized: "Group Container")
            case .savedState: String(localized: "Saved Window State")
            case .webData: String(localized: "Web Data")
            case .logs: String(localized: "Logs")
            case .crashReports: String(localized: "Crash Report")
            case .launchAgents: String(localized: "Launch Agent")
            case .launchDaemons: String(localized: "Launch Daemon")
            case .helpers: String(localized: "Privileged Helper")
            case .scripts: String(localized: "Scripts")
            case .temporary: String(localized: "Temporary Files")
            case .file: String(localized: "File")
            }
        }

        /// Other apps' containers: macOS guards what's inside, so measuring and moving them needs Full Disk Access.
        var isProtected: Bool { self == .containers || self == .groupContainers }

        static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let url: URL
    let kind: Kind
    /// Whether a folder named like the app counts here, not only its IDs.
    var matchesNames = false

    /// Every folder searched, in the user's Library and the system's.
    static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [LeftoverLocation] {
        let library = home.appendingPathComponent("Library")
        func user(_ path: String, _ kind: Kind, names: Bool = false) -> LeftoverLocation {
            LeftoverLocation(url: library.appendingPathComponent(path), kind: kind, matchesNames: names)
        }
        func system(_ path: String, _ kind: Kind, names: Bool = false) -> LeftoverLocation {
            LeftoverLocation(url: URL(fileURLWithPath: path), kind: kind, matchesNames: names)
        }
        var locations = [
            user("Application Support", .support, names: true),
            user("Preferences", .preferences),
            user("Preferences/ByHost", .preferences),
            user("Caches", .caches, names: true),
            user("Containers", .containers),
            user("Group Containers", .groupContainers),
            user("Saved Application State", .savedState),
            user("HTTPStorages", .webData),
            user("WebKit", .webData),
            user("Cookies", .webData),
            user("Logs", .logs, names: true),
            user("Logs/DiagnosticReports", .crashReports, names: true),
            user("LaunchAgents", .launchAgents),
            user("Application Scripts", .scripts),
            system("/Library/Application Support", .support, names: true),
            system("/Library/Preferences", .preferences),
            system("/Library/Caches", .caches, names: true),
            system("/Library/Logs", .logs, names: true),
            system("/Library/Logs/DiagnosticReports", .crashReports, names: true),
            system("/Library/LaunchAgents", .launchAgents),
            system("/Library/LaunchDaemons", .launchDaemons),
            system("/Library/PrivilegedHelperTools", .helpers),
        ]
        // The per-user cache and temporary folders under /private/var/folders.
        for name in [_CS_DARWIN_USER_CACHE_DIR, _CS_DARWIN_USER_TEMP_DIR] {
            if let path = confstr(name) {
                locations.append(LeftoverLocation(url: URL(fileURLWithPath: path), kind: .temporary))
            }
        }
        return locations
    }

    private static func confstr(_ name: Int32) -> String? {
        let length = Darwin.confstr(name, nil, 0)
        guard length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        let written = buffer.withUnsafeMutableBufferPointer { pointer in
            pointer.baseAddress!.withMemoryRebound(to: CChar.self, capacity: length) { Darwin.confstr(name, $0, length) }
        }
        guard written > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }
}

/// A file or folder an app left behind, or the app itself.
nonisolated struct Leftover: Identifiable, Hashable, Sendable {
    let url: URL
    let kind: LeftoverLocation.Kind
    /// Found only because its name contains the app's name or ID. Starts unticked.
    var isPartial = false
    /// Sammy can't move it as the user: it waits for an administrator password.
    var needsAdmin = false

    var id: URL { url }
}

/// What an app goes by on disk: its bundle IDs (its own and those of the helpers and extensions
/// inside it), its name, its developer's team ID, and the app groups it shares data through.
nonisolated struct AppIdentity: Hashable, Codable, Sendable {
    let url: URL
    let name: String
    /// The app's own ID first.
    let bundleIDs: [String]
    let teamID: String?
    let appGroups: [String]
    let isApple: Bool

    /// Frameworks many apps embed. Their IDs say nothing about which app a file belongs to.
    private static let sharedPrefixes = ["org.sparkle-project.", "com.microsoft.autoupdate", "com.google.keystone", "com.apple."]

    static func read(_ app: AppInfo) -> AppIdentity {
        var ids: [String] = app.bundleID.map { [$0] } ?? []
        let contents = app.url.appendingPathComponent("Contents")
        for folder in ["PlugIns", "XPCServices", "Helpers", "Library/LoginItems", "Library/LaunchServices", "Library/SystemExtensions"] {
            let urls = (try? FileManager.default.contentsOfDirectory(at: contents.appendingPathComponent(folder), includingPropertiesForKeys: nil)) ?? []
            for url in urls {
                // Helper tools in LaunchServices are plain files named by their ID.
                let id = Bundle(url: url)?.bundleIdentifier ?? (url.pathExtension.isEmpty && url.lastPathComponent.split(separator: ".").count >= 3 ? url.lastPathComponent : nil)
                if let id, !ids.contains(id), !sharedPrefixes.contains(where: { id.lowercased().hasPrefix($0) }) {
                    ids.append(id)
                }
            }
        }
        let signing = signingInfo(app.url)
        return AppIdentity(url: app.url, name: app.name, bundleIDs: ids, teamID: signing.teamID, appGroups: signing.groups, isApple: app.isApple)
    }

    /// The team ID and app groups from the app's code signature. Reads the signature without checking it.
    private static func signingInfo(_ url: URL) -> (teamID: String?, groups: [String]) {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return (nil, []) }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any] else { return (nil, []) }
        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        let groups = entitlements?["com.apple.security.application-groups"] as? [String] ?? []
        return (team, groups)
    }
}

/// Finds an app's leftovers by name, never by guessing what's inside a file. Anything another
/// installed app has a better claim to is left alone.
nonisolated enum LeftoverFinder {
    /// Folder names that are never an app's own, even when an app shares the name.
    private static let protectedNames: Set<String> = [
        "apple", "icloud", "mobiledocuments", "clouddocs", "cloudkit", "knowledge", "crashreporter",
        "diagnosticreports", "caches", "preferences", "logs", "library", "developer", "xcode",
        "safari", "mail", "messages", "photos", "music", "tv", "podcasts", "news", "notes",
        "reminders", "calendar", "contacts", "addressbook", "books", "maps", "finder", "dock",
        "systemsettings", "systempreferences", "google", "microsoft", "adobe", "mozilla", "jetbrains",
        "electron", "sparkle", "squirrel", "helper", "app", "data", "default", "user", "shared",
    ]

    static func find(
        for app: AppIdentity,
        among others: [AppIdentity],
        strictness: Strictness,
        locations: [LeftoverLocation] = LeftoverLocation.standard()
    ) -> [Leftover] {
        let others = others.filter { $0.url != app.url }
        // An ID, group, or team another app also has can't say whose a file is.
        let otherIDs = Set(others.flatMap { $0.bundleIDs + $0.appGroups }.map { $0.lowercased() })
        let ids = (app.bundleIDs + app.appGroups).map { $0.lowercased() }.filter { !otherIDs.contains($0) }
        let team = app.teamID.flatMap { team in others.contains { $0.teamID == team } ? nil : team.lowercased() }
        let name = normalized(app.name)
        let otherNames = others.map { normalized($0.name) }
        let namesUsable = name.count >= 3 && !protectedNames.contains(name) && !otherNames.contains(name)

        var found: [Leftover] = []
        var seen: Set<String> = []
        for location in locations {
            for url in children(of: location.url) {
                let file = url.lastPathComponent.lowercased()
                guard !seen.contains(url.path) else { continue }
                // Apple's own files only ever match Apple's apps, and only by ID.
                if file.hasPrefix("com.apple."), !app.isApple { continue }

                // Another app named in the file at least as fully owns it, whatever else matches.
                let ours = longestID(in: file, from: ids)
                let theirs = owner(of: file, others: others)
                if !theirs.isEmpty, theirs.count >= ours?.count ?? 0 { continue }

                var partial = false
                if ours != nil {
                    // Named with one of the app's IDs or groups.
                } else if strictness != .strict, let team, location.kind == .groupContainers, file.hasPrefix(team + ".") {
                    // A group container under the app's team, which no other installed app shares.
                } else if strictness != .strict, location.matchesNames, namesUsable, nameMatches(file, name: name, kind: location.kind) {
                    // A folder named like the app.
                } else if strictness == .deep, isPartialMatch(file, name: name, ids: ids, otherNames: otherNames, location: location, namesUsable: namesUsable) {
                    partial = true
                } else {
                    continue
                }
                seen.insert(url.path)
                found.append(Leftover(url: url, kind: location.kind, isPartial: partial, needsAdmin: needsAdmin(url)))
            }
        }
        return found.sorted { ($0.kind, $0.url.lastPathComponent.lowercased()) < ($1.kind, $1.url.lastPathComponent.lowercased()) }
    }

    /// Whether Sammy, as the user, can't move the item out of its folder.
    static func needsAdmin(_ url: URL) -> Bool {
        let manager = FileManager.default
        guard manager.isDeletableFile(atPath: url.path) else { return true }
        // Moving a folder to another folder also rewrites the folder itself.
        var isFolder: ObjCBool = false
        return manager.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue && !manager.isWritableFile(atPath: url.path)
    }

    /// Lowercased letters and digits only: "Elmedia Video Player" becomes "elmediavideoplayer".
    static func normalized(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// The longest of the IDs the file is named with: the ID itself, or the ID followed by
    /// ".", "-", or "_" (com.example.app.plist, com.example.app.savedState).
    private static func longestID(in file: String, from ids: [String]) -> String? {
        ids.filter { file == $0 || file.hasPrefix($0 + ".") || file.hasPrefix($0 + "-") || file.hasPrefix($0 + "_") }
            .max { $0.count < $1.count }
    }

    /// The longest ID of another app the file is named with, or "" when none is.
    private static func owner(of file: String, others: [AppIdentity]) -> String {
        longestID(in: file, from: others.flatMap { $0.bundleIDs + $0.appGroups }.map { $0.lowercased() }) ?? ""
    }

    private static func nameMatches(_ file: String, name: String, kind: LeftoverLocation.Kind) -> Bool {
        if kind == .crashReports {
            // Crash reports start with the app's name: "Firefox-2026-11-19-101500.ips".
            let stem = file.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
            return normalized(stem) == name
        }
        let stem = (file as NSString).deletingPathExtension
        return normalized(file) == name || normalized(stem) == name
    }

    private static func isPartialMatch(_ file: String, name: String, ids: [String], otherNames: [String], location: LeftoverLocation, namesUsable: Bool) -> Bool {
        if ids.contains(where: { $0.count >= 8 && file.contains($0) }) { return true }
        guard location.matchesNames, namesUsable, name.count >= 4 else { return false }
        let flat = normalized(file)
        // Left alone when a longer name of another app fits too: "Arkham" mustn't take "Arkham Exchange" files.
        return flat.contains(name) && !otherNames.contains { $0.count > name.count && flat.contains($0) }
    }

    private static func children(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    }
}
