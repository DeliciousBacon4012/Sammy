import AppKit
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

    enum InstallState: Equatable, Sendable {
        case working
        /// The app is open; it has to quit first.
        case needsQuit
        case done(String)
        case blocked([UpdateProblem])
        case failed(String)
    }

    enum StoreStatus: Equatable, Sendable {
        case upToDate
        case available(StoreRelease)
        /// The App Store doesn't list it here.
        case notListed
        case failed(String)
    }

    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled {
                results = [:]
                storeResults = [:]
                casks = nil
            }
        }
    }

    private(set) var apps: [SparkleApp]?
    /// Apps from the Mac App Store.
    private(set) var storeApps: [StoreApp] = []
    private(set) var storeResults: [URL: StoreStatus] = [:]
    private(set) var isFinding = false
    private(set) var isChecking = false
    private(set) var results: [URL: Status] = [:]
    private(set) var lastChecked: Date?
    /// Updates being installed, or that were, by app.
    private(set) var installs: [URL: InstallState] = [:]
    /// Homebrew updates being installed, or that were, by cask.
    private(set) var caskInstalls: [String: InstallState] = [:]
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
    @ObservationIgnored private let installer: UpdateInstaller
    @ObservationIgnored private let brewInstall: any CommandRunning
    @ObservationIgnored private var installTask: Task<Void, Never>?
    @ObservationIgnored private var task: Task<Void, Never>?

    static let enabledKey = "updates.enabled"

    init(fetcher: any FeedFetching = LiveFeedFetcher(), roots: [URL] = AppScanner.defaultRoots, defaults: UserDefaults = .standard, brewTool: Tool? = Homebrew.installed, brew: any CommandRunning = Homebrew.runner, installer: UpdateInstaller = UpdateInstaller(), brewInstall: any CommandRunning = Homebrew.installRunner) {
        self.installer = installer
        self.brewInstall = brewInstall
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

    /// App Store apps with an update first, then the rest by name.
    var sortedStoreApps: [StoreApp] {
        let hasUpdate = { (app: StoreApp) in
            if case .available = self.storeResults[app.id] { return true }
            return false
        }
        return storeApps.filter(hasUpdate) + storeApps.filter { !hasUpdate($0) }
    }

    /// Reads which apps have a Sparkle feed. Nothing leaves the Mac.
    func findApps() {
        guard !isFinding else { return }
        isFinding = true
        task = Task {
            (apps, storeApps) = await Self.find(roots)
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
            if apps == nil { (apps, storeApps) = await Self.find(roots) }
            async let feeds = Self.check(apps ?? [], fetcher: fetcher)
            async let store = Self.check(storeApps, fetcher: fetcher)
            async let outdated = Self.outdated(brewTool, commands: brew)
            results = await feeds
            storeResults = await store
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
        await installTask?.value
    }

    /// Has Homebrew download the update, checks it like a Sparkle one, then has Homebrew
    /// install it.
    func upgrade(_ cask: CaskUpdate) {
        guard let brewTool, caskInstalls[cask.id] != .working else { return }
        caskInstalls[cask.id] = .working
        let applications = roots.first ?? URL(fileURLWithPath: "/Applications")
        let (commands, unpack, facts) = (brewInstall, installer.commands, installer.facts)
        installTask = Task {
            switch await Homebrew.upgrade(cask, tool: brewTool, commands: commands, applications: applications, unpack: unpack, facts: facts) {
            case .installed(let version): caskInstalls[cask.id] = .done(version)
            case .blocked(let problems): caskInstalls[cask.id] = .blocked(problems)
            case .failed(let message): caskInstalls[cask.id] = .failed(message)
            }
        }
    }

    /// Downloads, checks, and installs a Sparkle update. An open app is asked to quit first,
    /// politely, so it can ask to save, and is opened again afterward.
    func update(_ app: SparkleApp, quitFirst: Bool = false) {
        guard case .available(let item) = results[app.id], installs[app.id] != .working else { return }
        let open = app.app.bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        if open != nil, !quitFirst {
            installs[app.id] = .needsQuit
            return
        }
        installs[app.id] = .working
        installTask = Task {
            if let open {
                open.terminate()
                for _ in 0..<20 where !open.isTerminated { try? await Task.sleep(for: .milliseconds(500)) }
                guard open.isTerminated else {
                    installs[app.id] = .failed(String(localized: "\(app.app.name) didn't quit."))
                    return
                }
            }
            switch await installer.install(app, item: item) {
            case .installed(let version):
                installs[app.id] = .done(version)
                results[app.id] = .upToDate
                if open != nil { _ = try? await NSWorkspace.shared.openApplication(at: app.app.url, configuration: NSWorkspace.OpenConfiguration()) }
            case .blocked(let problems):
                installs[app.id] = .blocked(problems)
            case .failed(let message):
                installs[app.id] = .failed(message)
            }
        }
    }

    @concurrent private static func outdated(_ tool: Tool?, commands: any CommandRunning) async -> [CaskUpdate]? {
        guard let tool else { return nil }
        return await Homebrew.outdatedCasks(tool, commands: commands)
    }

    @concurrent private static func find(_ roots: [URL]) async -> ([SparkleApp], [StoreApp]) {
        let apps = AppScanner.scan(roots)
        return (SparkleApp.find(in: apps), StoreApp.find(in: apps))
    }

    /// Asks the App Store about each app, a few at a time.
    @concurrent private static func check(_ apps: [StoreApp], fetcher: any FeedFetching) async -> [URL: StoreStatus] {
        await withTaskGroup(of: (URL, StoreStatus).self) { group in
            var results: [URL: StoreStatus] = [:]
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

    @concurrent private static func status(of app: StoreApp, fetcher: any FeedFetching) async -> StoreStatus {
        do {
            let data = try await fetcher.fetch(AppStoreLookup.url(for: app.bundleID))
            guard let release = AppStoreLookup.parse(data, bundleID: app.bundleID) else { return .notListed }
            let system = ProcessInfo.processInfo.operatingSystemVersion
            let running = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
            // A release this Mac can't run isn't offered by the App Store either.
            if let minimum = release.minimumSystemVersion, Version.isNewer(minimum, than: running) { return .upToDate }
            return Version.isNewer(release.version, than: app.app.version ?? "0") ? .available(release) : .upToDate
        } catch {
            return .failed(error.localizedDescription)
        }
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
