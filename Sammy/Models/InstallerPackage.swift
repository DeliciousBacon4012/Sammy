import Foundation

/// A package macOS's Installer put on this Mac, from its receipt in /var/db/receipts: what it
/// installed that's still there, and the receipt itself.
nonisolated struct InstallerPackage: Identifiable, Hashable, Sendable {
    /// Its package ID, like "net.mullvad.vpn".
    let id: String
    var version: String?
    var date: Date?
    /// The receipt's .plist. Its .bom beside it moves with it.
    let receipt: URL
    /// What it installed that's still there, each folder only when everything in it came from
    /// this package, and each app as a whole.
    var files: [PackageFile]

    var receiptFiles: [URL] {
        [receipt, receipt.deletingPathExtension().appendingPathExtension("bom")]
    }
}

nonisolated struct PackageFile: Identifiable, Hashable, Sendable {
    let url: URL
    var needsAdmin: Bool
    /// The package's receipt rather than something it installed.
    var isReceipt = false

    var id: URL { url }

    var leftover: Leftover { Leftover(url: url, kind: .support, needsAdmin: needsAdmin) }
}

/// Reads receipts, and works out which of a package's files can go without touching anything
/// else on the Mac.
nonisolated enum PackageFinder {
    static let receiptsFolder = URL(fileURLWithPath: "/var/db/receipts")

    /// Packages that aren't Apple's, by ID, without their files yet.
    static func receipts(in folder: URL = receiptsFolder) -> [(package: InstallerPackage, prefix: String)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return urls
            .filter { $0.pathExtension == "plist" }
            .compactMap { url in
                guard let plist = NSDictionary(contentsOf: url) as? [String: Any],
                      let id = plist["PackageIdentifier"] as? String,
                      !id.lowercased().hasPrefix("com.apple.")
                else { return nil }
                let package = InstallerPackage(
                    id: id,
                    version: plist["PackageVersion"] as? String,
                    date: plist["InstallDate"] as? Date,
                    receipt: url,
                    files: []
                )
                return (package, plist["InstallPrefixPath"] as? String ?? "/")
            }
            .sorted { $0.package.id.localizedStandardCompare($1.package.id) == .orderedAscending }
    }

    /// Of the paths a receipt lists (relative to where it installed), the fewest items that hold
    /// only what the package installed: an app as one item, a folder only when everything inside
    /// it is listed too, and otherwise the files one by one. Folders many programs share, like
    /// /usr/local/bin or /Library/LaunchDaemons, are never offered, and nothing in macOS's own
    /// or the users' folders is.
    /// - Parameters:
    ///   - root: the disk's root, "/" on a Mac and a temporary folder in tests.
    ///   - prefix: where the package installed, like "Applications" or "/".
    static func owned(_ listed: [String], prefix: String, root: URL = URL(fileURLWithPath: "/")) -> [URL] {
        let base = prefix.split(separator: "/").map(String.init)
        // Paths from the disk's root, without "./" or a trailing "/".
        let paths = listed.compactMap { line -> [String]? in
            let parts = base + line.split(separator: "/").map(String.init).filter { $0 != "." && !$0.isEmpty }
            guard parts.count > base.count, !parts.contains("..") else { return nil }
            return parts
        }
        let known = Set(paths.map { $0.joined(separator: "/") })
        var children: [String: [[String]]] = [:]
        for path in paths { children[path.dropLast().joined(separator: "/"), default: []].append(path) }

        var ownership: [String: Bool] = [:]
        func url(_ path: [String]) -> URL { path.reduce(root) { $0.appendingPathComponent($1) } }
        func attributes(_ path: [String]) -> [FileAttributeKey: Any]? {
            try? FileManager.default.attributesOfItem(atPath: url(path).path)
        }

        func isOwned(_ path: [String]) -> Bool {
            let key = path.joined(separator: "/")
            if let answer = ownership[key] { return answer }
            var answer = false
            if !isOffLimits(path), let type = attributes(path)?[.type] as? FileAttributeType {
                if type == .typeRegular {
                    answer = path.count >= 2
                } else if type == .typeDirectory, path.count >= 2, path.last?.lowercased().hasSuffix(".app") == true {
                    // An app updates itself in place, so its files drift from the receipt.
                    answer = true
                } else if isShared(path) {
                    // Like /etc, a link to /private/etc.
                    answer = false
                } else if type == .typeSymbolicLink {
                    answer = true
                } else if type == .typeDirectory {
                    let inside = (try? FileManager.default.contentsOfDirectory(atPath: url(path).path)) ?? []
                    answer = inside.filter { $0 != ".DS_Store" }.allSatisfy { name in
                        known.contains(key + "/" + name) && isOwned(path + [name])
                    }
                }
            }
            ownership[key] = answer
            return answer
        }

        var found: [URL] = []
        func visit(_ path: [String]) {
            guard attributes(path) != nil, !isOffLimits(path) else { return }
            if isOwned(path) {
                found.append(url(path))
            } else if (attributes(path)?[.type] as? FileAttributeType) == .typeDirectory {
                for child in children[path.joined(separator: "/")] ?? [] { visit(child) }
            }
        }
        // Start from the listed paths whose folder isn't listed: the install location's own entries.
        for path in paths where !known.contains(path.dropLast().joined(separator: "/")) {
            visit(path)
        }
        return found
    }

    /// Folders where nothing is ever offered: macOS's own, the users', and other disks.
    private static func isOffLimits(_ path: [String]) -> Bool {
        guard let first = path.first else { return true }
        if ["System", "Users", "Volumes", "dev", "var", "bin", "sbin", "cores"].contains(first) { return true }
        if first == "private", path.count > 1, path[1] == "var" { return true }
        if first == "usr", path.count > 1, path[1] != "local" { return true }
        return false
    }

    /// Folders programs share, which are never offered as a whole, only what's inside.
    private static func isShared(_ path: [String]) -> Bool {
        if path.count <= 2 { return true }
        return sharedNames.contains(path.last?.lowercased() ?? "")
    }

    private static let sharedNames: Set<String> = Set([
        "bin", "sbin", "lib", "libexec", "include", "share", "etc", "man", "doc", "info", "locale", "pkgconfig",
        "frameworks", "extensions", "launchdaemons", "launchagents", "privilegedhelpertools", "plug-ins",
        "components", "hal", "vst", "vst3", "clap", "audio", "midi drivers", "quicklook", "services",
        "preferencepanes", "screen savers", "application support", "caches", "preferences", "logs", "receipts",
        "fonts", "printers", "spotlight", "input methods", "internet plug-ins", "paths.d", "manpaths.d",
        "utilities", "resources", "versions",
    ] + (1...9).map { "man\($0)" })
}
