import OSLog

/// Shared loggers, one category per area. View them in Console.app by filtering on the subsystem.
nonisolated enum Log {
    static let subsystem = Bundle.main.bundleIdentifier ?? "Sammy"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let settings = Logger(subsystem: subsystem, category: "settings")
    static let apply = Logger(subsystem: subsystem, category: "apply")
}

extension Error {
    /// The error's domain and code, safe to log publicly. Its description stays private, since
    /// file errors name files and folders, and logs end up in bug reports.
    nonisolated var logCode: String {
        let error = self as NSError
        return "\(error.domain) \(error.code)"
    }
}
