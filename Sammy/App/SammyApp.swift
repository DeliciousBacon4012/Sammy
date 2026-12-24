import AppKit
import SwiftUI
import Translation
import os

@main
struct SammyApp: App {
    /// `-SammyDryRun 1` reads the real Mac but keeps every change in memory, for checking the
    /// app without changing anything.
    private static let isDryRun = UserDefaults.standard.bool(forKey: "SammyDryRun")
    /// `-SammyRealFileTools 1` lets a dry run use Apple's real translator, speech, and language
    /// models on sample files and requests. They only write copies beside the files given; no setting changes.
    private static let usesRealFileTools = UserDefaults.standard.bool(forKey: "SammyRealFileTools")
    @State private var model: SettingsModel
    @State private var apps: AppsModel
    @State private var orphans: OrphansModel
    @State private var developer: DeveloperFilesModel
    @State private var tools: CleanUpTools
    @State private var plugins: PluginsModel
    @State private var packages: PackagesModel
    @State private var network = NetworkIdentityModel(
        commands: ProcessRunner(),
        admin: isDryRun ? DryRunAdminRunner() : PasswordPromptRunner(),
        isDryRun: isDryRun
    )
    @State private var traces = TracesModel(wiper: TraceWiper(
        preferences: isDryRun ? DryRunPreferences() : SystemPreferences(),
        relauncher: SystemRelauncher(commands: ProcessRunner(), isDryRun: isDryRun),
        isDryRun: isDryRun
    ))
    @State private var wifi = WiFiNetworksModel(
        service: WiFiNetworks(commands: ProcessRunner(), admin: isDryRun ? DryRunAdminRunner() : PasswordPromptRunner()),
        isDryRun: isDryRun
    )
    @State private var media = MediaAlertsModel(notifier: isDryRun ? DryRunNotifier() as any MediaNotifying : LiveNotifier())
    @State private var listening = ListeningAppsModel(reader: ListeningAppsReader(commands: ProcessRunner()))
    @State private var lockDown = LockDownModel(actor: isDryRun ? DryRunLockDown() as any LockDownActing : LiveLockDown(), shortcuts: CarbonShortcut())
    @State private var startup = StartupItemsModel(
        reader: StartupItemsReader(commands: startupCommands),
        switcher: StartupSwitch(commands: ProcessRunner(), admin: isDryRun ? DryRunAdminRunner() : PasswordPromptRunner(), isDryRun: isDryRun)
    )
    @State private var permissions = PermissionsModel(
        reader: permissionsReader,
        resetter: PermissionReset(commands: ProcessRunner(), isDryRun: isDryRun)
    )
    @State private var compress = CompressModel(trash: isDryRun ? FolderTrash.dryRun : LiveTrash())
    @State private var scrub = ScrubModel(trash: isDryRun ? FolderTrash.dryRun : LiveTrash())
    @State private var blur = ScrubModel(mode: .blur, trash: isDryRun ? FolderTrash.dryRun : LiveTrash())
    @State private var suspicious: SuspiciousModel
    @State private var malware: MalwareScanModel
    @State private var verify = VerifyModel()
    @State private var diskMap = DiskMapModel(trash: isDryRun ? FolderTrash.dryRun : LiveTrash(), saved: .kept("DiskMaps", isDryRun: isDryRun))
    @State private var icloud = icloudDrive
    @State private var backups = deviceBackups
    @State private var photos = photosCleanup
    @State private var updates = appUpdates
    @State private var transcribe = appTranscribe
    /// A dry run never asks macOS for a translation: a made-up translator marks each line.
    /// Reads and writes only the files dropped on it, so dry runs use it as it is.
    @State private var searchable = SearchableModel()
    @State private var cutOut = CutOutModel()
    @State private var translate = isDryRun && !usesRealFileTools ? TranslateModel(fake: FakeTranslator(target: "dry run"), languages: ["en", "fr", "de", "es", "ja", "zh-Hans"]) : TranslateModel()
    // Dry runs use a stand-in, so they never depend on Apple Intelligence.
    @State private var explain = isDryRun
        ? ExplainModel(explainer: DryRunExplainer(), availability: { .available })
        : ExplainModel()
    @State private var ask = isDryRun && !usesRealFileTools
        ? AskSammy(picker: DryRunPicker(), availability: { .available })
        : AskSammy()
    @State private var virusTotal = VirusTotalModel(
        client: VirusTotalClient(fetcher: isDryRun ? DryRunFetcher() as any HTTPFetching : LiveFetcher()),
        // `-SammyDebugVirusTotalKey <key>` starts a dry run with a made-up key in memory.
        store: isDryRun ? MemoryKeyStore(UserDefaults.standard.string(forKey: "SammyDebugVirusTotalKey")) as any VirusTotalKeyStoring : KeychainKeyStore()
    )
    @State private var loginItem = LoginItem(controller: isDryRun ? DryRunLoginItem() : LiveLoginItem())
    @State private var updater = Updater(isTestCopy: isDryRun) {
        UserDefaults.standard.object(forKey: AppPreference.showsMenuBarIcon) as? Bool ?? true
    }
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(AppPreference.showsMenuBarIcon) private var showsMenuBarIcon = true

    private static var suspiciousFinder: SuspiciousFinder {
        var finder = SuspiciousFinder(startup: StartupItemsReader(commands: startupCommands), commands: ProcessRunner())
        finder.persistence = PersistenceReader(commands: ProcessRunner())
        #if DEBUG
        // `-SammyDebugBrowserSupport <folder>` reads browser profiles from a made-up Application
        // Support in a dry run, so testing doesn't ask for other apps' data.
        if isDryRun, let folder = UserDefaults.standard.string(forKey: "SammyDebugBrowserSupport") {
            finder.extensions = BrowserExtensionReader(support: URL(fileURLWithPath: folder))
            finder.persistence?.support = URL(fileURLWithPath: folder)
        }
        #endif
        return finder
    }

    private static var malwareScan: MalwareScanModel {
        var extra: [URL] = []
        #if DEBUG
        // `-SammyDebugYARARules <file>` adds rules to XProtect's in a dry run, so a scan of a
        // made-up folder can show a match without real malware.
        if isDryRun, let file = UserDefaults.standard.string(forKey: "SammyDebugYARARules") {
            extra.append(URL(fileURLWithPath: file))
        }
        #endif
        return MalwareScanModel(extraRules: extra, trash: isDryRun ? FolderTrash.dryRun : LiveTrash(), saved: .kept("MalwareScans", isDryRun: isDryRun))
    }

    private static var permissionsReader: PermissionsReader {
        #if DEBUG
        // `-SammyDebugTCCFolder <folder>` reads made-up permission databases (user.db and
        // system.db) in a dry run, since the test build has no Full Disk Access.
        if isDryRun, let folder = UserDefaults.standard.string(forKey: "SammyDebugTCCFolder") {
            let url = URL(fileURLWithPath: folder)
            return PermissionsReader(databases: [url.appendingPathComponent("user.db"), url.appendingPathComponent("system.db")])
        }
        #endif
        return PermissionsReader()
    }

    private static var icloudDrive: ICloudDriveModel {
        #if DEBUG
        // `-SammyDebugiCloudRoot <folder>` reads a made-up Mobile Documents in a dry run. Files
        // with "only" in their name stand for ones that aren't downloaded.
        if isDryRun, let folder = UserDefaults.standard.string(forKey: "SammyDebugiCloudRoot") {
            return ICloudDriveModel(root: URL(fileURLWithPath: folder), status: { url, _ in url.lastPathComponent.contains("only") ? .cloudOnly : .downloaded }, files: DryRunICloudFiles(), trash: FolderTrash.dryRun)
        }
        #endif
        return isDryRun ? ICloudDriveModel(files: DryRunICloudFiles(), trash: FolderTrash.dryRun) : ICloudDriveModel()
    }

    private static var deviceBackups: DeviceBackupsModel {
        #if DEBUG
        // `-SammyDebugBackupsRoot <folder>` reads made-up device backups in a dry run.
        if isDryRun, let folder = UserDefaults.standard.string(forKey: "SammyDebugBackupsRoot") {
            return DeviceBackupsModel(root: URL(fileURLWithPath: folder), trash: FolderTrash.dryRun)
        }
        #endif
        return DeviceBackupsModel(trash: isDryRun ? FolderTrash.dryRun : LiveTrash())
    }

    /// A dry run never touches the Photos library or asks for access to it: `-SammyDebugPhotosRoot
    /// <folder>` stands in for it, and `-SammyDebugPhotosAccess notAsked|denied` starts there.
    private static var photosCleanup: PhotosCleanupModel {
        #if DEBUG
        if isDryRun {
            let root = UserDefaults.standard.string(forKey: "SammyDebugPhotosRoot").map { URL(fileURLWithPath: $0) }
            let access: PhotoAccess = switch UserDefaults.standard.string(forKey: "SammyDebugPhotosAccess") {
            case "notAsked": .notAsked
            case "denied": .denied
            default: root == nil ? .notAsked : .allowed
            }
            return PhotosCleanupModel(library: FolderPhotoLibrary(root: root, access: access, trash: FolderTrash.dryRun))
        }
        #endif
        return PhotosCleanupModel(library: isDryRun ? FolderPhotoLibrary(root: nil, access: .notAsked, trash: FolderTrash.dryRun) : LivePhotoLibrary())
    }

    /// A dry run never asks a real update server: `-SammyDebugFeeds <folder>` answers each feed
    /// from "<host>.xml" there, and `-SammyDebugAppsRoot <folder>` lists apps from that folder.
    private static var appUpdates: UpdatesModel {
        let noFeeds = FolderFeedFetcher(folder: FileManager.default.temporaryDirectory.appendingPathComponent("Sammy Dry Run Feeds"))
        #if DEBUG
        if isDryRun {
            let feeds = UserDefaults.standard.string(forKey: "SammyDebugFeeds").map { FolderFeedFetcher(folder: URL(fileURLWithPath: $0)) } ?? noFeeds
            let roots = UserDefaults.standard.string(forKey: "SammyDebugAppsRoot").map { [URL(fileURLWithPath: $0)] } ?? AppScanner.defaultRoots
            // `-SammyDebugBrewOutdated <file>` answers for Homebrew; without it there's none.
            let brew = UserDefaults.standard.string(forKey: "SammyDebugBrewOutdated").flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
            // Installing moves apps only inside a made-up apps folder; otherwise nothing moves.
            let appsRoot = UserDefaults.standard.string(forKey: "SammyDebugAppsRoot")
            var installer = UpdateInstaller(downloader: FolderDownloader(folder: URL(fileURLWithPath: UserDefaults.standard.string(forKey: "SammyDebugFeeds") ?? "/nonexistent")), trash: appsRoot == nil ? DryRunTrash() : FolderTrash.dryRun)
            // `-SammyDebugTrustUpdates 1` passes the signature checks for made-up, unsigned apps.
            if appsRoot != nil, UserDefaults.standard.bool(forKey: "SammyDebugTrustUpdates") {
                installer.facts = { url in
                    var facts = UpdateFacts.read(url)
                    facts.teamID = "DRYRUN0000"
                    facts.isIntact = true
                    facts.isNotarized = true
                    return facts
                }
            }
            // Homebrew installs never run in a dry run: answers come from the feeds folder.
            let brewInstall: any CommandRunning = UserDefaults.standard.string(forKey: "SammyDebugFeeds").map { BrewFolderRunner(folder: URL(fileURLWithPath: $0)) } ?? NoCommandRunner()
            return UpdatesModel(fetcher: feeds, roots: roots, brewTool: brew == nil ? nil : .brew, brew: SavedOutputRunner(text: brew ?? ""), installer: installer, brewInstall: brewInstall)
        }
        #endif
        return isDryRun ? UpdatesModel(fetcher: noFeeds, brewTool: nil, installer: UpdateInstaller(downloader: FolderDownloader(folder: URL(fileURLWithPath: "/nonexistent")), trash: DryRunTrash()), brewInstall: NoCommandRunner()) : UpdatesModel()
    }

    /// A dry run never downloads a speech model or runs Apple's: a made-up transcriber answers,
    /// and `-SammyDebugSpeechInstalled en-US,fr-FR` says which languages are already here
    /// (English by default, none when empty).
    private static var appTranscribe: TranscribeModel {
        guard isDryRun, !usesRealFileTools else { return TranscribeModel() }
        let installed = (UserDefaults.standard.string(forKey: "SammyDebugSpeechInstalled") ?? "en-US").split(separator: ",").map { Locale(identifier: String($0)) }
        let supported = ["en-US", "en-GB", "fr-FR", "de-DE", "es-ES", "ja-JP"].map { Locale(identifier: $0) }
        return TranscribeModel(transcriber: FakeTranscriber(delay: .milliseconds(500)), models: FakeSpeechModels(supported: supported, installed: installed))
    }

    /// Runs `sfltool dumpbtm` for Startup Items and Suspicious Items. A dry run never runs it:
    /// `-SammyDebugBTMDump <file>` answers with a saved list, or there are no startup items.
    private static var startupCommands: any CommandRunning {
        #if DEBUG
        if isDryRun {
            let dump = UserDefaults.standard.string(forKey: "SammyDebugBTMDump").flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
            return SavedDumpRunner(dump: dump ?? "")
        }
        #endif
        return ProcessRunner(timeout: .seconds(30))
    }

    #if DEBUG
    /// Answers `sfltool dumpbtm` with a saved list and runs everything else.
    /// Stands in for Homebrew's install steps from a folder, and runs nothing: `info` reads
    /// "brew-info-<cask>.json", `--cache` points at "<cask>.zip", and `upgrade` only logs.
    private struct BrewFolderRunner: CommandRunning {
        let folder: URL
        func run(_ tool: Tool, _ arguments: [String]) async -> CommandOutput? {
            let cask = arguments.last ?? ""
            switch arguments.first {
            case "info": return (try? String(contentsOf: folder.appendingPathComponent("brew-info-\(cask).json"), encoding: .utf8)).map { CommandOutput(status: 0, text: $0) }
            case "--cache": return CommandOutput(status: 0, text: folder.appendingPathComponent("\(cask).zip").path)
            default:
                Log.apply.info("Dry run: would run brew \(arguments.joined(separator: " "), privacy: .public)")
                return CommandOutput(status: 0, text: "")
            }
        }
    }

    /// Answers every command with the same saved text, and runs nothing.
    private struct SavedOutputRunner: CommandRunning {
        let text: String
        func run(_ tool: Tool, _ arguments: [String]) async -> CommandOutput? {
            CommandOutput(status: 0, text: text)
        }
    }

    private struct SavedDumpRunner: CommandRunning {
        let dump: String
        func run(_ tool: Tool, _ arguments: [String]) async -> CommandOutput? {
            tool == .sfltool ? CommandOutput(status: 0, text: dump) : await ProcessRunner().run(tool, arguments)
        }
    }
    #endif

    init() {
        var roots = AppScanner.defaultRoots
        #if DEBUG
        // `-SammyDebugAppRoot <folder>` adds an app folder, so a dry run can watch a test app leave.
        if Self.isDryRun, let extra = UserDefaults.standard.string(forKey: "SammyDebugAppRoot") {
            roots.append(URL(fileURLWithPath: extra))
        }
        #endif
        // Sammy opens on Smart Care.
        let model = SettingsModel(services: .live(dryRun: Self.isDryRun))
        model.selection = .smartCare
        _model = State(initialValue: model)
        let apps = AppsModel(services: .live(dryRun: Self.isDryRun), roots: roots)
        _apps = State(initialValue: apps)
        let orphans = OrphansModel(
            apps: apps,
            watcher: AppWatcher(),
            notifier: Self.isDryRun ? DryRunNotifier() : LiveNotifier()
        )
        _orphans = State(initialValue: orphans)
        let suspicious = SuspiciousModel(finder: Self.suspiciousFinder)
        _suspicious = State(initialValue: suspicious)
        _developer = State(initialValue: DeveloperFilesModel(apps: apps))
        let malware = Self.malwareScan
        _malware = State(initialValue: malware)
        _tools = State(initialValue: CleanUpTools(apps: apps, orphans: orphans, suspicious: suspicious, malware: malware, isDryRun: Self.isDryRun))
        _plugins = State(initialValue: PluginsModel(apps: apps))
        _packages = State(initialValue: PackagesModel(apps: apps))
        #if DEBUG
        // `-SammyDebugDumpReadings <path>` writes what every setting reads as, for checking the
        // reader against `defaults read`. It only reads.
        if let path = UserDefaults.standard.string(forKey: "SammyDebugDumpReadings") {
            Task.detached {
                let readings = await SettingsReader.live().readAll()
                let lines = Catalog.all.map { "\($0.id) = \(readings[$0.id].map { String(describing: $0) } ?? "missing")" }
                try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
            }
        }
        #endif
    }

    /// SwiftUI puts the icon up over its next few passes, so this looks for it a few times.
    private func watchMenuBarIconForDrops() async {
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(300))
            if !showsMenuBarIcon || appDelegate.watchMenuBarIconForDrops() { return }
        }
    }

    /// The status item reports its visibility back on every update. Writing only real changes
    /// keeps that from feeding another update, which otherwise never stops.
    private var menuBarIconShown: Binding<Bool> {
        Binding(
            get: { showsMenuBarIcon },
            set: { shown in if shown != showsMenuBarIcon { showsMenuBarIcon = shown } }
        )
    }

    private var work: RunningWork {
        RunningWork(settings: model, apps: apps, updates: updates, orphans: orphans, developer: developer, plugins: plugins, packages: packages, diskMap: diskMap, icloud: icloud, backups: backups, photos: photos, network: network, wifi: wifi, listening: listening, lockDown: lockDown, traces: traces, startup: startup, permissions: permissions, compress: compress, scrub: scrub, blur: blur, transcribe: transcribe, translate: translate, searchable: searchable, cutOut: cutOut, suspicious: suspicious, malware: malware, verify: verify, tools: tools)
    }

    /// Counts and switches only, for the summary to paste into a bug report.
    private func summary() -> [String] {
        [
            "Full Disk Access \(FullDiskAccess.isGranted ? "allowed" : "not allowed")",
            "Changes waiting \(model.waitingCount)",
            "Watching for malware \(tools.watch.isOn ? "on" : "off")\(Self.isDryRun ? ", dry run" : "")",
        ]
    }

    var body: some Scene {
        Window("Sammy", id: "main") {
            SettingsWindow(model: model, apps: apps, orphans: orphans, developer: developer, plugins: plugins, packages: packages, network: network, wifi: wifi, media: media, listening: listening, lockDown: lockDown, traces: traces, startup: startup, permissions: permissions, compress: compress, scrub: scrub, blur: blur, suspicious: suspicious, malware: malware, virusTotal: virusTotal, verify: verify, explain: explain, ask: ask, diskMap: diskMap, icloud: icloud, backups: backups, photos: photos, updates: updates, transcribe: transcribe, translate: translate, searchable: searchable, cutOut: cutOut, tools: tools, work: work)
                .capsuleControls()
                .environment(tools.networkWatch)
                .frame(minWidth: 860, minHeight: 560)
                // Translate's session lives here, not on its page, so clicking another section
                // doesn't stop a batch. macOS asks here before downloading a language.
                .opensWelcomeOnFirstLaunch()
                .translationTask(translate.configuration) { session in
                    await translate.run(using: LiveTranslator(session: session))
                }
                .task {
                    appDelegate.settings = model
                    appDelegate.compress = compress
                    appDelegate.work = work
                    traces.startSchedule()
                    network.startSchedule()
                    media.startWatching()
                    tools.watch.start()
                    tools.networkWatch.start()
                    lockDown.registerShortcut()
                    await watchMenuBarIconForDrops()
                }
                .onChange(of: showsMenuBarIcon) {
                    Task { await watchMenuBarIconForDrops() }
                }
                #if DEBUG
                .task {
                    DebugCommands.listen(to: model, apps: apps, orphans: orphans, developer: developer, plugins: plugins, packages: packages, network: network, wifi: wifi, media: media, listening: listening, lockDown: lockDown, traces: traces, startup: startup, permissions: permissions, compress: compress, scrub: scrub, blur: blur, suspicious: suspicious, malware: malware, virusTotal: virusTotal, verify: verify, explain: explain, ask: ask, diskMap: diskMap, icloud: icloud, backups: backups, photos: photos, updates: updates, transcribe: transcribe, translate: translate, searchable: searchable, cutOut: cutOut, tools: tools)
                    // `-SammyDebugAppearance light` or `dark` forces one appearance, for screenshots.
                    if let name = UserDefaults.standard.string(forKey: "SammyDebugAppearance") {
                        NSApp.appearance = NSAppearance(named: name == "dark" ? .darkAqua : .aqua)
                    }
                }
                #endif
        }
        .defaultSize(width: 1_100, height: 760)
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands()
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton(updater: updater)
            }
            CommandGroup(replacing: .help) {
                HelpMenu()
            }
            CommandGroup(replacing: .importExport) {
                ProfileMenuItems(model: model)
            }
        }

        Settings {
            AppSettingsView(apps: apps, orphans: orphans, loginItem: loginItem, virusTotal: virusTotal, watch: tools.watch, network: tools.networkWatch, updater: updater, summary: summary)
        }

        Window("Welcome to Sammy", id: WindowID.welcome) {
            WelcomeView(loginItem: loginItem, isDryRun: Self.isDryRun) {
                model.selection = .setUp
                model.isOpeningProfile = true
            }
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled)

        MenuBarExtra(isInserted: menuBarIconShown) {
            MenuBarPanel(model: model, orphans: orphans, lockDown: lockDown, updater: updater)
        } label: {
            MenuBarLabel(model: model, orphans: orphans)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct HelpMenu: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HelpMenuItems {
            openWindow(id: WindowID.welcome)
        } selectTroubleshooting: {
            UserDefaults.standard.set(SettingsTab.advanced.rawValue, forKey: AppPreference.settingsTab)
        }
    }
}

/// File › Save This Setup… and Set Up from a File…, which bring the window back if it was closed.
private struct ProfileMenuItems: View {
    let model: SettingsModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Save This Setup…") {
            openWindow(id: "main")
            model.isSavingProfile = true
        }
        .disabled(!model.hasRead)
        Button("Set Up from a File…") {
            openWindow(id: "main")
            model.isOpeningProfile = true
        }
    }
}
