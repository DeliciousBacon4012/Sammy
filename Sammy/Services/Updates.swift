import Foundation

/// One release in a Sparkle appcast.
nonisolated struct AppcastItem: Equatable, Sendable {
    /// `sparkle:version`, compared with the app's CFBundleVersion.
    let version: String
    /// `sparkle:shortVersionString`, the version people see.
    let shortVersion: String?
    let url: URL?
    let length: Int64?
    /// `sparkle:edSignature`: the download's EdDSA signature, checked with the app's own key.
    let edSignature: String?
    let minimumSystemVersion: String?
    /// A beta or other channel; only releases outside one are offered.
    let channel: String?
    let releaseNotes: URL?

    var displayVersion: String { shortVersion ?? version }
}

/// Reads Sparkle's appcast format: an RSS feed whose items carry `sparkle:` details.
nonisolated enum Appcast {
    static func parse(_ data: Data) -> [AppcastItem] {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { return reader.items }
        return reader.items
    }

    /// The newest release this Mac can run, outside any beta channel.
    static func newest(in items: [AppcastItem], system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> AppcastItem? {
        let running = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        return items
            .filter { $0.channel == nil }
            .filter { $0.minimumSystemVersion.map { !Version.isNewer($0, than: running) } ?? true }
            .max { Version.isNewer($1.version, than: $0.version) }
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var items: [AppcastItem] = []
        private var inItem = false
        private var element = ""
        private var text = ""
        private var fields: [String: String] = [:]
        private var enclosure: [String: String] = [:]

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if name == "item" {
                inItem = true
                fields = [:]
                enclosure = [:]
            } else if inItem, name == "enclosure" {
                enclosure = attributes
            }
            element = name
            text = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard inItem else { return }
            if name == "item" {
                inItem = false
                // Sparkle takes the version from the item, or from its enclosure in older feeds.
                guard let version = fields["sparkle:version"] ?? enclosure["sparkle:version"] else { return }
                items.append(AppcastItem(
                    version: version,
                    shortVersion: fields["sparkle:shortVersionString"] ?? enclosure["sparkle:shortVersionString"],
                    url: enclosure["url"].flatMap(URL.init(string:)),
                    length: enclosure["length"].flatMap { Int64($0) },
                    edSignature: enclosure["sparkle:edSignature"],
                    minimumSystemVersion: fields["sparkle:minimumSystemVersion"],
                    channel: fields["sparkle:channel"],
                    releaseNotes: fields["sparkle:releaseNotesLink"].flatMap(URL.init(string:))
                ))
            } else {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { fields[name] = value }
            }
            text = ""
        }
    }
}

/// Compares versions the way Sparkle does: "1.10" is newer than "1.9", and "2.0b1" comes
/// before "2.0".
nonisolated enum Version {
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(candidate, current) == .orderedDescending
    }

    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let left = parts(a)
        let right = parts(b)
        for index in 0..<max(left.count, right.count) {
            switch (index < left.count ? left[index] : nil, index < right.count ? right[index] : nil) {
            case let (.number(x)?, .number(y)?):
                if x != y { return x < y ? .orderedAscending : .orderedDescending }
            case let (.text(x)?, .text(y)?):
                if x != y { return x < y ? .orderedAscending : .orderedDescending }
            case (.number?, .text?):
                // "2.0.1" is newer than "2.0b".
                return .orderedDescending
            case (.text?, .number?):
                return .orderedAscending
            case (.number?, nil):
                return .orderedDescending
            case (.text?, nil):
                // "2.0b1" is older than "2.0".
                return .orderedAscending
            case (nil, .number?):
                return .orderedAscending
            case (nil, .text?):
                return .orderedDescending
            case (nil, nil):
                return .orderedSame
            }
        }
        return .orderedSame
    }

    private enum Part: Equatable {
        case number(Int)
        case text(String)
    }

    private static func parts(_ version: String) -> [Part] {
        var parts: [Part] = []
        var current = ""
        var isNumber = false
        func flush() {
            guard !current.isEmpty else { return }
            parts.append(isNumber ? .number(Int(current) ?? 0) : .text(current.lowercased()))
            current = ""
        }
        for character in version {
            if character == "." || character == "-" || character == " " {
                flush()
            } else if character.isNumber != isNumber || current.isEmpty {
                flush()
                isNumber = character.isNumber
                current.append(character)
            } else {
                current.append(character)
            }
        }
        flush()
        return parts
    }
}

/// An installed app that updates itself with Sparkle, and where it looks.
nonisolated struct SparkleApp: Identifiable, Hashable, Sendable {
    var id: URL { app.url }
    let app: AppInfo
    /// The app's CFBundleVersion, which appcasts are compared with.
    let bundleVersion: String
    let feed: URL
    /// The app's EdDSA key for its updates, when it has one.
    let publicKey: String?

    /// Finds the apps whose Info.plist names a Sparkle feed. Nothing leaves the Mac.
    static func find(in apps: [AppInfo]) -> [SparkleApp] {
        apps.compactMap { app in
            guard let info = NSDictionary(contentsOf: app.url.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
                  let feed = (info["SUFeedURL"] as? String).flatMap(URL.init(string:)), feed.scheme == "https",
                  let version = info["CFBundleVersion"] as? String
            else { return nil }
            return SparkleApp(app: app, bundleVersion: version, feed: feed, publicKey: info["SUPublicEDKey"] as? String)
        }
        .sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
    }
}

/// Fetches an appcast. The live one asks each developer's server, which tells them the app is
/// installed; tests and dry runs answer from files.
nonisolated protocol FeedFetching: Sendable {
    func fetch(_ url: URL) async throws -> Data
}

nonisolated struct LiveFeedFetcher: FeedFetching {
    nonisolated enum FetchError: LocalizedError {
        case notHTTPS
        case status(Int)

        var errorDescription: String? {
            switch self {
            case .notHTTPS: String(localized: "The feed isn't on a secure connection.")
            case .status(let code): String(localized: "The server answered \(code).")
            }
        }
    }

    /// No cookies, no cache, and no saved credentials: each check carries only what it must.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    func fetch(_ url: URL) async throws -> Data {
        guard url.scheme == "https" else { throw FetchError.notHTTPS }
        let (data, response) = try await Self.session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw FetchError.status(http.statusCode) }
        return data
    }
}

/// Answers from files in a folder: a feed from one named after its host, like
/// "example.com.xml", and an App Store lookup from one named after the bundle identifier, like
/// "com.example.app.json".
nonisolated struct FolderFeedFetcher: FeedFetching {
    let folder: URL

    func fetch(_ url: URL) async throws -> Data {
        let bundleID = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "bundleId" }?.value
        return try Data(contentsOf: folder.appendingPathComponent(bundleID.map { $0 + ".json" } ?? (url.host() ?? "feed") + ".xml"))
    }
}
