import Foundation

/// What hides in System Data on the disk map: free and purgeable space, local Time Machine
/// snapshots, and the folders macOS fills with caches, logs, temporary files, and memory.
nonisolated struct SystemData: Equatable, Sendable {
    nonisolated enum Kind: String, CaseIterable, Sendable {
        case userCaches, systemCaches, temporary, userLogs, systemLogs, virtualMemory

        var title: String {
            switch self {
            case .userCaches: String(localized: "Your Caches")
            case .systemCaches: String(localized: "System Caches")
            case .temporary: String(localized: "Temporary Files")
            case .userLogs: String(localized: "Your Logs")
            case .systemLogs: String(localized: "System Logs")
            case .virtualMemory: String(localized: "Memory on Disk")
            }
        }

        var detail: String {
            switch self {
            case .userCaches: String(localized: "Apps keep copies here to start faster. They make them again when they're removed.")
            case .systemCaches: String(localized: "Caches macOS and apps share between accounts.")
            case .temporary: String(localized: "Your account's temporary and cache folders. macOS clears them when you restart.")
            case .userLogs: String(localized: "Records apps keep of what they did.")
            case .systemLogs: String(localized: "Records macOS keeps. Old ones are removed by themselves.")
            case .virtualMemory: String(localized: "Swap and the sleep image. macOS manages them; they shrink when memory frees up.")
            }
        }

        func url(home: URL, temporary: URL) -> URL {
            switch self {
            case .userCaches: home.appendingPathComponent("Library/Caches")
            case .systemCaches: URL(fileURLWithPath: "/Library/Caches")
            // $TMPDIR's parent holds the account's T (temporary) and C (caches) folders.
            case .temporary: temporary.deletingLastPathComponent()
            case .userLogs: home.appendingPathComponent("Library/Logs")
            case .systemLogs: URL(fileURLWithPath: "/private/var/log")
            case .virtualMemory: URL(fileURLWithPath: "/private/var/vm")
            }
        }
    }

    nonisolated struct Part: Identifiable, Equatable, Sendable {
        var id: Kind { kind }
        let kind: Kind
        let url: URL
        let size: Int64
        /// Folders inside that couldn't be read, so the size may be short.
        let unreadable: Int
    }

    var capacity: Int64 = 0
    /// Free right now.
    var available: Int64 = 0
    /// Free once macOS removes what it can by itself: snapshots, caches it manages, and the like.
    var availableForImportant: Int64 = 0
    /// Local Time Machine snapshots, newest first.
    var snapshots: [Date] = []
    var parts: [Part] = []

    var purgeable: Int64 { max(0, availableForImportant - available) }
    var used: Int64 { max(0, capacity - available) }
}

nonisolated enum SystemDataReader {
    /// Reads the volume, its snapshots, and each part's size. Only reads.
    @concurrent static func read(volume: URL = URL(fileURLWithPath: "/"), home: URL = .homeDirectory, temporary: URL = URL(fileURLWithPath: NSTemporaryDirectory()), commands: any CommandRunning) async -> SystemData {
        var data = SystemData()
        let values = try? volume.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        data.capacity = Int64(values?.volumeTotalCapacity ?? 0)
        data.available = Int64(values?.volumeAvailableCapacity ?? 0)
        data.availableForImportant = values?.volumeAvailableCapacityForImportantUsage ?? data.available
        if let output = await commands.run(.tmutil, ["listlocalsnapshots", volume.path]), output.status == 0 {
            data.snapshots = snapshots(output.text)
        }
        data.parts = SystemData.Kind.allCases.map { kind in
            let url = kind.url(home: home, temporary: temporary)
            let (size, unreadable) = DiskScanner.totalSize(url)
            return SystemData.Part(kind: kind, url: url, size: size, unreadable: unreadable)
        }
        .sorted { $0.size > $1.size }
        return data
    }

    /// `tmutil listlocalsnapshots`: one "com.apple.TimeMachine.2026-11-26-120000.local" a line.
    static func snapshots(_ text: String) -> [Date] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return text.components(separatedBy: .newlines)
            .compactMap { line -> Date? in
                let name = line.trimmingCharacters(in: .whitespaces)
                guard name.hasPrefix("com.apple.TimeMachine."), name.hasSuffix(".local") else { return nil }
                let stamp = name.dropFirst("com.apple.TimeMachine.".count).dropLast(".local".count)
                return formatter.date(from: String(stamp))
            }
            .sorted(by: >)
    }
}
