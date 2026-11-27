import Foundation
import Observation

/// Clean Up › App Updates: the apps that update through Sparkle, and, once checking is turned
/// on, which have a newer version. Off until turned on, since each check tells the app's
/// developer it's installed.
@Observable
final class UpdatesModel {
    enum Status: Equatable, Sendable {
        case upToDate
        case available(AppcastItem)
        case failed(String)
    }

    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled {
                results = [:]
                casks = nil
            }
        }
    }

    private(set) var apps: [SparkleApp]?
    private(set) var isFinding = false
    private(set) var isChecking = false
    private(set) var results: [URL: Status] = [:]
    private(set) var lastChecked: Date?
    /// Homebrew casks with a newer version, after a check; nil before one.
    private(set) var casks: [CaskUpdate]?
    /// Homebrew was asked and didn't answer with a list.
    private(set) var brewFailed = false
    /// Where Homebrew is, when it's installed.
    let brewTool: Tool?

    @ObservationIgnored private let fetcher: any FeedFetching
    @ObservationIgnored private let roots: [URL]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let brew: any CommandRunning
    @ObservationIgnored private var task: Task<Void, Never>?

    static let enabledKey = "updates.enabled"

    init(fetcher: any FeedFetching = LiveFeedFetcher(), roots: [URL] = AppScanner.defaultRoots, defaults: UserDefaults = .standard, brewTool: Tool? = Homebrew.installed, brew: any CommandRunning = Homebrew.runner) {
        self.fetcher = fetcher
        self.brewTool = brewTool
        self.brew = brew
        self.roots = roots
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: Self.enabledKey)
    }

    var available: [(app: SparkleApp, item: AppcastItem)] {
        (apps ?? []).compactMap { app in
            if case .available(let item) = results[app.id] { return (app, item) }
            return nil
        }
    }

    /// Apps with an update first, then the rest by name.
    func sorted(_ apps: [SparkleApp]) -> [SparkleApp] {
        let hasUpdate = Set(available.map(\.app.id))
        return apps.filter { hasUpdate.contains($0.id) } + apps.filter { !hasUpdate.contains($0.id) }
    }

    /// Reads which apps have a Sparkle feed. Nothing leaves the Mac.
    func findApps() {
        guard !isFinding else { return }
        isFinding = true
        task = Task {
            apps = await Self.find(roots)
            isFinding = false
        }
    }

    /// Asks each feed for its newest release, a few at a time. Only when checking is on.
    func check() {
        guard isEnabled, !isChecking else { return }
        isChecking = true
        let previous = task
        task = Task {
            await previous?.value
            if apps == nil { apps = await Self.find(roots) }
            async let feeds = Self.check(apps ?? [], fetcher: fetcher)
            async let outdated = Self.outdated(brewTool, commands: brew)
            results = await feeds
            if brewTool != nil {
                let found = await outdated
                casks = found ?? []
                brewFailed = found == nil
            }
            lastChecked = .now
            isChecking = false
        }
    }

    func waitUntilDone() async {
        await task?.value
    }

    @concurrent private static func outdated(_ tool: Tool?, commands: any CommandRunning) async -> [CaskUpdate]? {
        guard let tool else { return nil }
        return await Homebrew.outdatedCasks(tool, commands: commands)
    }

    @concurrent private static func find(_ roots: [URL]) async -> [SparkleApp] {
        SparkleApp.find(in: AppScanner.scan(roots))
    }

    @concurrent private static func check(_ apps: [SparkleApp], fetcher: any FeedFetching) async -> [URL: Status] {
        await withTaskGroup(of: (URL, Status).self) { group in
            var results: [URL: Status] = [:]
            var pending = apps[...]
            func add() {
                guard let app = pending.popFirst() else { return }
                group.addTask { (app.id, await status(of: app, fetcher: fetcher)) }
            }
            for _ in 0..<4 { add() }
            while let (id, status) = await group.next() {
                results[id] = status
                add()
            }
            return results
        }
    }

    @concurrent private static func status(of app: SparkleApp, fetcher: any FeedFetching) async -> Status {
        do {
            let data = try await fetcher.fetch(app.feed)
            let items = Appcast.parse(data)
            guard !items.isEmpty else { return .failed(String(localized: "The feed lists no releases.")) }
            guard let newest = Appcast.newest(in: items), Version.isNewer(newest.version, than: app.bundleVersion) else { return .upToDate }
            return .available(newest)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
