import Foundation

/// What the running copy knows about itself. The shared parts use this instead of an app's name,
/// so the same files work in Billy, Sammy, and Manny.
nonisolated enum ThisApp {
    static let name = info("CFBundleExecutable") ?? "App"
    static let version = info("CFBundleShortVersionString") ?? "?"
    static let build = info("CFBundleVersion") ?? "?"
    /// The version shown to people, such as "3.5.0 (10)".
    static let displayVersion = "\(version) (\(build))"
    static let bundleID = Bundle.main.bundleIdentifier ?? name

    static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
    #if DEBUG
    static let isDebugBuild = true
    #else
    static let isDebugBuild = false
    #endif

    /// The app's public page on GitHub: the repository its update list is in.
    static let website: URL? = {
        guard let feed = info("SUFeedURL").flatMap({ URL(string: $0) }), feed.pathComponents.count > 2 else { return nil }
        return URL(string: "https://github.com/\(feed.pathComponents[1])/\(feed.pathComponents[2])")
    }()

    /// Application Support/<bundle ID>, where the app keeps its own files.
    static let dataFolder = URL.applicationSupportDirectory.appending(path: bundleID, directoryHint: .isDirectory)

    /// The value of a launch argument named for the app: `debugValue("Feed")` reads `-BillyDebugFeed`.
    static func debugValue(_ key: String) -> String? {
        UserDefaults.standard.string(forKey: "\(name)Debug\(key)")
    }

    private static func info(_ key: String) -> String? {
        Bundle.main.object(forInfoDictionaryKey: key) as? String
    }
}
