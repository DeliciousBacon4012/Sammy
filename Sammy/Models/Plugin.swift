import Foundation

/// Something an app or installer added to macOS itself: an audio plug-in, a Quick Look
/// preview, a screen saver, a Safari extension, and so on. Apple's own are never listed.
nonisolated struct PluginItem: Identifiable, Hashable, Sendable {
    nonisolated enum Kind: Int, CaseIterable, Identifiable, Sendable {
        case audio, quickLook, screenSavers, spotlight, preferencePanes, inputMethods, colorPickers, services, internetPlugins, safari

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .audio: String(localized: "Audio Plug-ins")
            case .quickLook: String(localized: "Quick Look")
            case .screenSavers: String(localized: "Screen Savers")
            case .spotlight: String(localized: "Spotlight Importers")
            case .preferencePanes: String(localized: "Preference Panes")
            case .inputMethods: String(localized: "Input Methods")
            case .colorPickers: String(localized: "Color Pickers")
            case .services: String(localized: "Services and Quick Actions")
            case .internetPlugins: String(localized: "Internet Plug-ins")
            case .safari: String(localized: "Safari Extensions")
            }
        }

        /// One of them, for a row with nothing more specific to say.
        var noun: String {
            switch self {
            case .audio: String(localized: "Audio plug-in")
            case .quickLook: String(localized: "Quick Look preview")
            case .screenSavers: String(localized: "Screen saver")
            case .spotlight: String(localized: "Spotlight importer")
            case .preferencePanes: String(localized: "Preference pane")
            case .inputMethods: String(localized: "Input method")
            case .colorPickers: String(localized: "Color picker")
            case .services: String(localized: "Quick Action")
            case .internetPlugins: String(localized: "Internet plug-in")
            case .safari: String(localized: "Safari extension")
            }
        }
    }

    let url: URL
    let kind: Kind
    let name: String
    /// What kind of audio plug-in it is, like "Audio Unit" or "VST3".
    var format: String?
    var bundleID: String?
    var version: String?
    /// In /Library, for every user: moving it needs an administrator password.
    var needsAdmin = false
    /// A Safari extension lives inside its app, so it goes when the app does, not on its own.
    var app: String?

    var id: URL { url }

    /// The row's second line.
    var detail: String {
        if let app { return String(localized: "Comes with \(app). Remove the app to remove it, or turn it off in Safari's settings.") }
        let parts = [format, version.map { String(localized: "Version \($0)") }, bundleID].compactMap { $0 }
        return parts.isEmpty ? kind.noun : parts.joined(separator: " · ")
    }

    /// How Clean Up's shared Trash and Put Back see it.
    var leftover: Leftover { Leftover(url: url, kind: .support, needsAdmin: needsAdmin) }
}

/// Finds plug-ins in the user's Library and the system's.
nonisolated enum PluginFinder {
    struct Folder: Sendable {
        let path: String
        let kind: PluginItem.Kind
        /// Only bundles with these endings count, so caches and settings files are skipped.
        let extensions: Set<String>
        var format: String?
    }

    /// Plug-in folders, inside a Library.
    static let folders: [Folder] = [
        Folder(path: "Audio/Plug-Ins/Components", kind: .audio, extensions: ["component"], format: String(localized: "Audio Unit")),
        Folder(path: "Audio/Plug-Ins/VST", kind: .audio, extensions: ["vst"], format: "VST"),
        Folder(path: "Audio/Plug-Ins/VST3", kind: .audio, extensions: ["vst3"], format: "VST3"),
        Folder(path: "Audio/Plug-Ins/CLAP", kind: .audio, extensions: ["clap"], format: "CLAP"),
        Folder(path: "Application Support/Avid/Audio/Plug-Ins", kind: .audio, extensions: ["aaxplugin"], format: "AAX"),
        Folder(path: "Audio/Plug-Ins/HAL", kind: .audio, extensions: ["driver", "plugin"], format: String(localized: "Audio Driver")),
        Folder(path: "Audio/Plug-Ins/MAS", kind: .audio, extensions: ["bundle"], format: "MAS"),
        Folder(path: "Audio/MIDI Drivers", kind: .audio, extensions: ["plugin"], format: String(localized: "MIDI Driver")),
        Folder(path: "QuickLook", kind: .quickLook, extensions: ["qlgenerator"]),
        Folder(path: "Screen Savers", kind: .screenSavers, extensions: ["saver", "qtz"]),
        Folder(path: "Spotlight", kind: .spotlight, extensions: ["mdimporter"]),
        Folder(path: "PreferencePanes", kind: .preferencePanes, extensions: ["prefpane"]),
        Folder(path: "Input Methods", kind: .inputMethods, extensions: ["app", "bundle", "inputplugin"]),
        Folder(path: "ColorPickers", kind: .colorPickers, extensions: ["colorpicker"]),
        Folder(path: "Services", kind: .services, extensions: ["workflow", "service"]),
        Folder(path: "Internet Plug-Ins", kind: .internetPlugins, extensions: ["plugin", "webplugin"]),
    ]

    /// The system's plug-in folders, where moving needs an administrator, for the move's safety check.
    static func systemFolders(_ system: URL = URL(fileURLWithPath: "/Library")) -> [URL] {
        folders.map { system.appendingPathComponent($0.path) }
    }

    /// Every plug-in in the user's Library, then the system's, then Safari extensions, by kind.
    static func find(home: URL, system: URL = URL(fileURLWithPath: "/Library"), safari: [PluginItem]) -> [PluginItem] {
        let libraries = [(home.appendingPathComponent("Library"), false), (system, true)]
        var found: [PluginItem] = []
        for folder in folders {
            for (library, isSystem) in libraries {
                let urls = (try? FileManager.default.contentsOfDirectory(at: library.appendingPathComponent(folder.path), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                for url in urls.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending })
                where folder.extensions.contains(url.pathExtension.lowercased()) {
                    let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
                    let bundleID = info["CFBundleIdentifier"] as? String
                    if bundleID?.lowercased().hasPrefix("com.apple.") == true { continue }
                    found.append(PluginItem(
                        url: url,
                        kind: folder.kind,
                        name: url.deletingPathExtension().lastPathComponent,
                        format: folder.format,
                        bundleID: bundleID,
                        version: info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String,
                        needsAdmin: isSystem && LeftoverFinder.needsAdmin(url)
                    ))
                }
            }
        }
        found += safari
        return PluginItem.Kind.allCases.flatMap { kind in found.filter { $0.kind == kind } }
    }

    /// Kinds of Safari extension, as pluginkit names them.
    static let safariProtocols = ["com.apple.Safari.web-extension", "com.apple.Safari.extension", "com.apple.Safari.content-blocker"]

    /// Safari extensions from `pluginkit -mAv -p <protocol>`, whose lines end in the extension's
    /// path after a tab: "+    com.example.ext(1.0)\t<UUID>\t<date>\t/Applications/Example.app/…/Ext.appex".
    static func safariExtensions(fromPluginKit text: String) -> [PluginItem] {
        text.split(separator: "\n").compactMap { line -> PluginItem? in
            let fields = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count >= 2, let path = fields.last, path.hasPrefix("/"), path.hasSuffix(".appex") else { return nil }
            // "+    com.example.ext(1.0)": a flag, the ID, and the version.
            let identity = fields[0].drop { !$0.isLetter && !$0.isNumber }
            let bundleID = identity.split(separator: "(").first.map(String.init)
            if bundleID?.lowercased().hasPrefix("com.apple.") == true { return nil }
            let version = identity.split(separator: "(").dropFirst().first.map { String($0.dropLast()) }
            let url = URL(fileURLWithPath: path)
            let app = url.pathComponents.first { $0.hasSuffix(".app") }.map { ($0 as NSString).deletingPathExtension }
            return PluginItem(url: url, kind: .safari, name: url.deletingPathExtension().lastPathComponent, bundleID: bundleID, version: version, app: app)
        }
    }
}
