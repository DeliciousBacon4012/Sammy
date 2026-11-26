import Foundation

/// An extension in a Firefox- or Chromium-family browser, as the browser's own profile lists
/// it. Safari's are in Plug-ins, which macOS lists for every app.
nonisolated struct BrowserExtension: Hashable, Sendable {
    var browser: String
    var name: String
    var id: String
    /// Came through the browser's store: signed by Mozilla, or installed from the Chrome Web Store.
    var isFromStore: Bool
    var installed: Date?
    var folder: URL?
}

nonisolated struct BrowserExtensionReader: Sendable {
    /// ~/Library/Application Support, or a made-up one in tests and dry runs.
    var support = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")

    /// Folders under Application Support, with the browser's name.
    static let firefoxFamily: [(String, String)] = [
        ("Firefox", "Firefox"), ("MullvadBrowser", "Mullvad Browser"), ("librewolf", "LibreWolf"),
        ("zen", "Zen"), ("Waterfox", "Waterfox"), ("TorBrowser-Data/Browser", "Tor Browser"),
    ]
    static let chromiumFamily: [(String, String)] = [
        ("Google/Chrome", "Chrome"), ("Google/Chrome Beta", "Chrome Beta"), ("Chromium", "Chromium"),
        ("BraveSoftware/Brave-Browser", "Brave"), ("Microsoft Edge", "Edge"), ("Arc/User Data", "Arc"),
        ("Vivaldi", "Vivaldi"), ("com.operasoftware.Opera", "Opera"), ("Helium", "Helium"),
    ]

    func read() -> [BrowserExtension] {
        let files = FileManager.default
        var found: [BrowserExtension] = []
        for (folder, browser) in Self.firefoxFamily {
            let profiles = support.appendingPathComponent(folder).appendingPathComponent("Profiles")
            for profile in (try? files.contentsOfDirectory(at: profiles, includingPropertiesForKeys: nil)) ?? [] {
                if let data = try? Data(contentsOf: profile.appendingPathComponent("extensions.json")) {
                    found += Self.firefox(data, browser: browser)
                }
            }
        }
        for (folder, browser) in Self.chromiumFamily {
            let root = support.appendingPathComponent(folder)
            for profile in (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                let extensions = profile.appendingPathComponent("Extensions")
                for name in ["Secure Preferences", "Preferences"] {
                    if let data = try? Data(contentsOf: profile.appendingPathComponent(name)) {
                        found += Self.chromium(data, browser: browser, extensions: extensions)
                    }
                }
            }
        }
        // A Chromium profile may list the same extension in both files.
        var seen = Set<String>()
        return found.filter { seen.insert("\($0.browser) \($0.id) \($0.folder?.path ?? "")").inserted }
    }

    /// Firefox's extensions.json: extensions in the profile, not built in. Mozilla signs every
    /// extension it reviews (signedState 2 or more).
    static func firefox(_ data: Data, browser: String) -> [BrowserExtension] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let addons = json["addons"] as? [[String: Any]] else { return [] }
        return addons.compactMap { addon in
            guard addon["type"] as? String == "extension",
                  let location = addon["location"] as? String, !["app-builtin", "app-system-defaults", "app-system-addons"].contains(location),
                  let id = addon["id"] as? String else { return nil }
            let name = (addon["defaultLocale"] as? [String: Any])?["name"] as? String ?? id
            let installed = (addon["installDate"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
            return BrowserExtension(browser: browser, name: name, id: id, isFromStore: (addon["signedState"] as? Int ?? 0) >= 2,
                                    installed: installed, folder: (addon["path"] as? String).map(URL.init(fileURLWithPath:)))
        }
    }

    /// Chromium's Preferences: `extensions.settings`, leaving out the browser's own parts.
    static func chromium(_ data: Data, browser: String, extensions: URL) -> [BrowserExtension] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let settings = (json["extensions"] as? [String: Any])?["settings"] as? [String: [String: Any]] else { return [] }
        return settings.compactMap { id, setting in
            // 5 and 10 are parts of the browser itself.
            let location = setting["location"] as? Int ?? 0
            guard location != 5, location != 10 else { return nil }
            let folder = extensions.appendingPathComponent(id)
            let manifest = setting["manifest"] as? [String: Any] ?? installedManifest(in: folder) ?? [:]
            guard manifest["theme"] == nil else { return nil }
            let name = localized(manifest["name"] as? String ?? id, manifest: manifest, folder: folder)
            // Chromium counts microseconds from 1601.
            let installed = (setting["first_install_time"] as? String ?? setting["install_time"] as? String)
                .flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1_000_000 - 11_644_473_600) }
            return BrowserExtension(browser: browser, name: name, id: id, isFromStore: setting["from_webstore"] as? Bool == true,
                                    installed: installed, folder: folder)
        }
    }

    /// The manifest of the newest version folder.
    private static func installedManifest(in folder: URL) -> [String: Any]? {
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted { $0.compare($1, options: .numeric) == .orderedAscending }
        guard let version = versions.last,
              let data = try? Data(contentsOf: folder.appendingPathComponent(version).appendingPathComponent("manifest.json")) else { return nil }
        var manifest = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        manifest["_folder"] = folder.appendingPathComponent(version).path
        return manifest
    }

    /// "__MSG_appName__" names come from the extension's default messages.
    private static func localized(_ name: String, manifest: [String: Any], folder: URL) -> String {
        guard name.hasPrefix("__MSG_"), name.hasSuffix("__"), let base = manifest["_folder"] as? String,
              let locale = manifest["default_locale"] as? String,
              let data = try? Data(contentsOf: URL(fileURLWithPath: base).appendingPathComponent("_locales/\(locale)/messages.json")),
              let messages = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]]
        else { return name }
        let key = String(name.dropFirst(6).dropLast(2))
        let match = messages.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value["message"] as? String
        return match ?? name
    }
}
