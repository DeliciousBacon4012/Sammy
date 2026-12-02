import Foundation

/// Something macOS or an app keeps that can go: caches, logs, installers already used, and the
/// like. Each one comes back when it's needed, or was never needed again.
nonisolated struct JunkItem: Identifiable, Hashable, Sendable {
    nonisolated enum Kind: Int, CaseIterable, Identifiable, Sendable {
        case userCaches, macOSCaches, logs, systemFiles, installers, deviceUpdates, mailDownloads, brokenPreferences

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .userCaches: String(localized: "App Caches")
            case .macOSCaches: String(localized: "macOS Caches")
            case .logs: String(localized: "Logs and Crash Reports")
            case .systemFiles: String(localized: "System Caches and Logs")
            case .installers: String(localized: "Installers in Downloads")
            case .deviceUpdates: String(localized: "iPhone and iPad Updates")
            case .mailDownloads: String(localized: "Mail Attachments")
            case .brokenPreferences: String(localized: "Broken Preferences")
            }
        }
    }

    let url: URL
    let kind: Kind
    var title: String
    /// What it holds, and what clearing it costs.
    let detail: String
    /// Starts unticked, for `reason`.
    var keepsByDefault = false
    /// Why it starts unticked.
    var reason: String?
    var needsAdmin = false

    var id: URL { url }

    /// How Clean Up's shared Trash and Put Back see it.
    var leftover: Leftover {
        Leftover(url: url, kind: kind == .logs || kind == .systemFiles && url.path.contains("/Logs") ? .logs : .caches, needsAdmin: needsAdmin)
    }
}

/// Finds junk under a home folder and a system Library (both replaceable for tests). It reads
/// names, dates, and preference files only; nothing is changed.
nonisolated enum SystemJunk {
    /// Cache folders Developer Files lists, so they're left to it.
    static let developerCaches: Set<String> = [
        "com.apple.dt.Xcode", "Homebrew", "Yarn", "pnpm", "pip", "CocoaPods",
        "org.swift.swiftpm", "org.carthage.CarthageKit", "go-build",
    ]

    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "iso", "xip"]

    /// - Parameters:
    ///   - running: bundle IDs of apps open now; their caches start unticked.
    ///   - readsProtected: whether to look in Downloads and Mail's folder. Without Full Disk
    ///     Access, reading them makes macOS ask for permission, so they're skipped.
    ///   - now: for how old an installer is.
    static func find(home: URL, library: URL = URL(fileURLWithPath: "/Library"), running: Set<String>, readsProtected: Bool = true, now: Date = .now) -> [JunkItem] {
        let homeLibrary = home.appendingPathComponent("Library")
        var items: [JunkItem] = []
        items += caches(in: homeLibrary.appendingPathComponent("Caches"), running: running)
        items += logs(in: homeLibrary.appendingPathComponent("Logs"))
        items += systemFiles(in: library)
        if readsProtected {
            items += installers(in: home.appendingPathComponent("Downloads"), now: now)
        }
        items += deviceUpdates(in: homeLibrary)
        let mail = homeLibrary.appendingPathComponent("Containers/com.apple.mail/Data/Library/Mail Downloads")
        if readsProtected, holdsFiles(mail) {
            items.append(JunkItem(url: mail, kind: .mailDownloads, title: String(localized: "Mail Downloads"),
                                  detail: String(localized: "Copies of attachments you opened. The messages keep the originals.")))
        }
        items += brokenPreferences(in: homeLibrary.appendingPathComponent("Preferences"))
        return items
    }

    /// One row per app's cache folder. macOS's own get their own section; they and those of
    /// apps open now start unticked.
    static func caches(in folder: URL, running: Set<String>) -> [JunkItem] {
        entries(of: folder).compactMap { url in
            let name = url.lastPathComponent
            guard !developerCaches.contains(name), holdsFiles(url) else { return nil }
            let isMacOS = name.hasPrefix("com.apple.")
            var item = JunkItem(url: url, kind: isMacOS ? .macOSCaches : .userCaches, title: name,
                                detail: isMacOS
                                    ? String(localized: "Files a part of macOS keeps to work faster. It makes them again.")
                                    : String(localized: "Files the app saved to open faster. It makes them again."))
            if running.contains(name) {
                item.keepsByDefault = true
                item.reason = String(localized: "Open now. Quit it first.")
            } else if isMacOS {
                item.keepsByDefault = true
                item.reason = String(localized: "Can be slow to make again.")
            }
            return item
        }
    }

    /// macOS caches smaller than this aren't listed: there's little to gain, and many of them.
    static let smallestMacOSCache: Int64 = 1_000_000

    /// Logs by app, with crash reports as one row.
    static func logs(in folder: URL) -> [JunkItem] {
        entries(of: folder).compactMap { url in
            guard holdsFiles(url) else { return nil }
            if url.lastPathComponent == "DiagnosticReports" {
                return JunkItem(url: url, kind: .logs, title: String(localized: "Crash Reports"),
                                detail: String(localized: "Reports from apps that quit unexpectedly."))
            }
            return JunkItem(url: url, kind: .logs, title: url.lastPathComponent,
                            detail: String(localized: "Records an app wrote while it ran."))
        }
    }

    /// Other apps' caches and logs for the whole Mac. Moving them needs the administrator password,
    /// so they start unticked. macOS's own are left alone.
    static func systemFiles(in library: URL) -> [JunkItem] {
        var items: [JunkItem] = []
        for (folder, detail) in [
            ("Caches", String(localized: "Files kept for every user. The app makes them again.")),
            ("Logs", String(localized: "Records kept for every user.")),
        ] {
            for url in entries(of: library.appendingPathComponent(folder)) {
                let name = url.lastPathComponent
                guard !name.hasPrefix("com.apple."), holdsFiles(url) else { continue }
                let needsAdmin = !FileManager.default.isWritableFile(atPath: url.deletingLastPathComponent().path)
                let title = name == "DiagnosticReports" ? String(localized: "Crash Reports for Every User") : name
                items.append(JunkItem(url: url, kind: .systemFiles, title: title, detail: detail,
                                      keepsByDefault: needsAdmin,
                                      reason: needsAdmin ? String(localized: "Needs your password.") : nil,
                                      needsAdmin: needsAdmin))
            }
        }
        return items
    }

    /// Disk images and installer packages in Downloads. This week's start unticked, in case
    /// they haven't been used yet.
    static func installers(in downloads: URL, now: Date) -> [JunkItem] {
        let week = now.addingTimeInterval(-7 * 86_400)
        return entries(of: downloads).compactMap { url in
            guard installerExtensions.contains(url.pathExtension.lowercased()) else { return nil }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            let isNew = modified > week
            return JunkItem(url: url, kind: .installers, title: url.lastPathComponent,
                            detail: String(localized: "An installer. Once the app is installed, it isn't needed."),
                            keepsByDefault: isNew,
                            reason: isNew ? String(localized: "Downloaded this week.") : nil)
        }
    }

    /// Software updates Finder downloaded for iPhone, iPad, and iPod.
    static func deviceUpdates(in homeLibrary: URL) -> [JunkItem] {
        ["iPhone", "iPad", "iPod"].compactMap { device in
            let url = homeLibrary.appendingPathComponent("iTunes/\(device) Software Updates")
            guard holdsFiles(url) else { return nil }
            return JunkItem(url: url, kind: .deviceUpdates, title: String(localized: "\(device) Software Updates"),
                            detail: String(localized: "Updates already installed on a device, or downloaded again when needed."))
        }
    }

    /// Preference files that no longer open as a property list. The app writes a new one.
    /// Files Sammy isn't allowed to read are left out: that isn't the same as broken.
    static func brokenPreferences(in folder: URL) -> [JunkItem] {
        entries(of: folder).compactMap { url in
            guard url.pathExtension == "plist", let data = try? Data(contentsOf: url) else { return nil }
            guard (try? PropertyListSerialization.propertyList(from: data, format: nil)) == nil else { return nil }
            return JunkItem(url: url, kind: .brokenPreferences, title: url.lastPathComponent,
                            detail: String(localized: "Can't be read anymore. The app starts with its default settings."))
        }
    }

    private static func entries(of folder: URL) -> [URL] {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])) ?? []
        return found.filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// A file, or a folder with at least one file somewhere inside.
    static func holdsFiles(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { return false }
        guard isFolder.boolValue else { return true }
        let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [], errorHandler: { _, _ in true })
        while let next = enumerator?.nextObject() as? URL {
            if (try? next.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { return true }
        }
        return false
    }
}
