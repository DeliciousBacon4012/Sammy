import Foundation

/// One installed app.
nonisolated struct AppInfo: Identifiable, Hashable, Sendable {
    let url: URL
    /// The name Finder shows, without .app.
    let name: String
    let bundleID: String?
    let version: String?

    var id: URL { url }

    /// Apple's own apps. Web apps made in Safari carry Apple's prefix but are the user's own.
    var isApple: Bool {
        guard let bundleID else { return false }
        return bundleID.hasPrefix("com.apple.") && !bundleID.hasPrefix("com.apple.Safari.WebApp.")
    }
}

/// Finds installed apps and how much space they take. Runs off the main thread.
nonisolated enum AppScanner {
    static var defaultRoots: [URL] {
        [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }

    /// Apps in each folder, and in folders one level down, like a vendor's folder of apps.
    /// Links are skipped, so nothing is listed twice.
    static func scan(_ roots: [URL] = defaultRoots) -> [AppInfo] {
        var apps: [AppInfo] = []
        var seen: Set<String> = []
        for root in roots {
            for url in contents(of: root) {
                if url.pathExtension == "app" {
                    if let app = info(at: url), seen.insert(url.path).inserted { apps.append(app) }
                } else if isPlainFolder(url) {
                    for inner in contents(of: url) where inner.pathExtension == "app" {
                        if let app = info(at: inner), seen.insert(inner.path).inserted { apps.append(app) }
                    }
                }
            }
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func info(at url: URL) -> AppInfo? {
        guard let bundle = Bundle(url: url) else { return nil }
        let info = bundle.infoDictionary ?? [:]
        return AppInfo(
            url: url,
            name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
            bundleID: bundle.bundleIdentifier,
            version: info["CFBundleShortVersionString"] as? String
        )
    }

    /// The space a file or folder takes on disk, counting everything inside.
    static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }) else {
            return 0
        }
        var total: Int64 = 0
        if let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true {
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }

    private static func contents(of folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return urls.filter { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true }
    }

    private static func isPlainFolder(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return false }
        return values.isDirectory == true && values.isPackage != true
    }
}
