import Foundation
import OSLog

/// File checks the reader needs: whether an app is still installed, whether a folder is hidden.
nonisolated protocol FileChecking: Sendable {
    func exists(_ path: String) -> Bool
    func isHidden(_ path: String) -> Bool?
    var homePath: String { get }
}

/// File changes a few settings make: showing ~/Library, making the screenshots folder.
nonisolated protocol FileStore: FileChecking {
    func setHidden(_ hidden: Bool, path: String) throws
    func createFolder(_ path: String) throws
}

nonisolated struct LocalFiles: FileStore {
    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    func isHidden(_ path: String) -> Bool? {
        try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isHiddenKey]).isHidden
    }

    var homePath: String { NSHomeDirectory() }

    func setHidden(_ hidden: Bool, path: String) throws {
        var url = URL(fileURLWithPath: path)
        var values = URLResourceValues()
        values.isHidden = hidden
        try url.setResourceValues(values)
    }

    func createFolder(_ path: String) throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }
}

/// For `-SammyDryRun 1`: real reads, logged changes kept in memory.
nonisolated final class DryRunFiles: FileStore, @unchecked Sendable {
    private let base = LocalFiles()
    private let lock = NSLock()
    private var hidden: [String: Bool] = [:]
    private var folders: Set<String> = []

    func exists(_ path: String) -> Bool { lock.withLock { folders.contains(path) } || base.exists(path) }
    func isHidden(_ path: String) -> Bool? { lock.withLock { hidden[path] } ?? base.isHidden(path) }
    var homePath: String { base.homePath }

    func setHidden(_ hidden: Bool, path: String) throws {
        Log.apply.info("Dry run: would \(hidden ? "hide" : "show", privacy: .public) a folder")
        lock.withLock { self.hidden[path] = hidden }
    }

    func createFolder(_ path: String) throws {
        Log.apply.info("Dry run: would create a folder")
        lock.withLock { _ = folders.insert(path) }
    }
}

/// Reads what every setting is set to on this Mac. It only reads: nothing here changes anything.
nonisolated struct SettingsReader: Sendable {
    var preferences: any PreferencesReading
    var commands: any CommandRunning
    var files: any FileChecking
    /// Safari keeps its settings where only apps with Full Disk Access can read them.
    var hasFullDiskAccess: Bool
    var isAdministrator: @Sendable () -> Bool? = SystemStatus.currentUserIsAdministrator

    static func live() -> SettingsReader {
        SammyServices.live(dryRun: true).reader
    }

    /// FileVault, System Integrity Protection, and the account type, for the status bar.
    @concurrent
    func readSystemStatus() async -> SystemStatus {
        async let fileVault = commands.run(.fdesetup, ["status"])
        async let integrity = commands.run(.csrutil, ["status"])
        let isAdministrator = isAdministrator()
        return SystemStatus(
            fileVault: await fileVault.flatMap(SystemStatus.fileVaultIsOn),
            integrityProtection: await integrity.flatMap(SystemStatus.integrityProtectionIsOn),
            isAdministrator: isAdministrator
        )
    }

    /// Every setting in the catalog, read at the same time, off the main thread.
    @concurrent
    func readAll(_ settings: [Setting] = Catalog.all) async -> [String: Reading] {
        await withTaskGroup(of: (String, Reading).self) { group in
            for setting in settings {
                group.addTask { (setting.id, await reading(of: setting)) }
            }
            var readings: [String: Reading] = [:]
            for await (id, reading) in group {
                readings[id] = reading
            }
            return readings
        }
    }

    func reading(of setting: Setting) async -> Reading {
        // Admin settings are read through macOS's tools; only changing them takes the access.
        if setting.needs.contains(.fullDiskAccess), !setting.needsAdmin, !hasFullDiskAccess {
            return .unknown(.needsFullDiskAccess)
        }
        if let app = setting.relaunches.first(where: { $0.bundleIdentifier.map(preferences.hasHome) == false }) {
            return .unknown(.neverOpened(app))
        }
        switch setting.storage {
        case .preference(let key):
            if let stored = preferences.value(for: key) {
                return Self.reading(Self.shown(stored, for: setting), for: setting)
            }
            if let macDefault = setting.macDefault {
                return .value(macDefault, isDefault: true)
            }
            return .notSet
        case .recipe(let recipe):
            return await read(recipe, for: setting)
        }
    }

    /// The stored value in the form the control uses, so a switch stored as 1 reads as "on".
    static func shown(_ stored: Value, for setting: Setting) -> Value {
        switch setting.control {
        case .toggle(let on, let off):
            if stored.matches(on) { return on }
            if stored.matches(off) { return off }
            return stored
        case .choice(let choices, _):
            return choices.first { $0.value.matches(stored) }?.value ?? stored
        case .number(_, _, let unit):
            guard let number = stored.number else { return stored }
            // Some are stored as 32-bit decimals, so 0.15 comes back as 0.15000000596.
            return unit.isWhole ? .int(Int(number.rounded())) : .double((number * 10_000).rounded() / 10_000)
        case .text, .action:
            return stored
        }
    }

    // MARK: Recipes

    private func read(_ recipe: Recipe, for setting: Setting) async -> Reading {
        switch recipe {
        case .dockClearApps:
            let apps = preferences.count(for: dock("persistent-apps"))
            let others = preferences.count(for: dock("persistent-others"))
            return .action(done: apps == 0 && (others ?? 0) == 0)
        case .hotCornersOff:
            // A new Mac puts Quick Note in the bottom-right corner, so an unset corner isn't off.
            let corners = ["tl", "tr", "bl", "br"].map { preferences.value(for: dock("wvous-\($0)-corner"))?.number }
            return .action(done: corners.allSatisfy { $0 == 1 || $0 == 0 })
        case .expandedSaveDialog:
            return toggle(global("NSNavPanelExpandedStateForSaveMode"), for: setting)
        case .expandedPrintDialog:
            return toggle(global("PMPrintingExpandedStateForPrint"), for: setting)
        case .finderNewWindowsHome:
            let target = preferences.value(for: user("com.apple.finder", "NewWindowTarget"))
            return result(target == .string("PfHm"), for: setting)
        case .libraryFolderVisible:
            guard let hidden = files.isHidden(files.homePath + "/Library") else { return .unknown(.failed) }
            return result(!hidden, for: setting)
        case .controlCenterIcons:
            // Off only once every one is explicitly hidden; unset ones follow macOS, which shows some.
            let shown = Self.controlCenterItems.map { preferences.value(for: host("com.apple.controlcenter", "NSStatusItem Visible \($0)")) }
            return result(!shown.allSatisfy { $0?.matches(.bool(false)) == true }, for: setting)
        case .clockDetails:
            let clock = "com.apple.menuextra.clock"
            let on = ["Show24Hour", "ShowSeconds", "ShowDayOfWeek"].allSatisfy { preferences.value(for: user(clock, $0))?.matches(.bool(true)) == true }
                && preferences.value(for: user(clock, "ShowDate"))?.matches(.int(1)) == true
            return result(on, for: setting)
        case .screenshotFolder:
            guard case .string(let path)? = preferences.value(for: user("com.apple.screencapture", "location")) else {
                return .value(setting.macDefault ?? .string("~/Desktop"), isDefault: true)
            }
            return .value(.string(Self.abbreviated(path, home: files.homePath)), isDefault: false)
        case .trackpadClickPressure:
            return stored(user("com.apple.AppleMultitouchTrackpad", "FirstClickThreshold"), for: setting)
        case .tapToClick:
            return toggle(user("com.apple.AppleMultitouchTrackpad", "Clicking"), for: setting)
        case .threeFingerDrag:
            return toggle(user("com.apple.AppleMultitouchTrackpad", "TrackpadThreeFingerDrag"), for: setting)
        case .siri:
            return toggle(user("com.apple.assistant.support", "Assistant Enabled"), for: setting)
        case .handoff:
            return toggle(host("com.apple.coreservices.useractivityd", "ActivityAdvertisingAllowed"), for: setting)
        case .safariDevelopMenu:
            return toggle(user("com.apple.Safari", "IncludeDevelopMenu"), for: setting)
        case .textEditUTF8:
            let keys = ["PlainTextEncoding", "PlainTextEncodingForWrite"]
            return result(keys.allSatisfy { preferences.value(for: user("com.apple.TextEdit", $0))?.matches(.int(4)) == true }, for: setting)
        case .activityMonitorSortsByCPU:
            let monitor = "com.apple.ActivityMonitor"
            let on = preferences.value(for: user(monitor, "SortColumn")) == .string("CPUUsage")
                && preferences.value(for: user(monitor, "SortDirection"))?.matches(.int(0)) == true
            return result(on, for: setting)
        case .autoSecurityUpdates:
            // Missing keys mean macOS's default, which is on.
            let file = "/Library/Preferences/com.apple.SoftwareUpdate"
            let on = ["AutomaticCheckEnabled", "CriticalUpdateInstall", "ConfigDataInstall"].allSatisfy {
                preferences.value(for: PreferenceKey(domain: file, key: $0, scope: .system))?.matches(.bool(true)) ?? true
            }
            return result(on, for: setting)
        case .shareAnalytics:
            let key = PreferenceKey(domain: "/Library/Application Support/CrashReporter/DiagnosticMessagesHistory", key: "AutoSubmit", scope: .system)
            guard let value = preferences.value(for: key) else { return .notSet }
            return result(value.matches(.bool(true)), for: setting)
        case .deleteApp(let app):
            return .action(done: !files.exists(app.paths[0]))
        case .startupChime:
            guard let output = await commands.run(.nvram, ["StartupMute"]) else { return .unknown(.failed) }
            return result(!Self.isStartupMuted(output), for: setting)
        case .screenLockImmediately:
            return await parsed(.sysadminctl, ["-screenLock", "status"], Self.locksImmediately, for: setting)
        case .firewall:
            return await parsed(.socketfilterfw, ["--getglobalstate"], Self.firewallIsOn, for: setting)
        case .stealthMode:
            return await parsed(.socketfilterfw, ["--getstealthmode"], Self.stealthModeIsOn, for: setting)
        case .gatekeeper:
            return await parsed(.spctl, ["--status"], Self.gatekeeperIsOn, for: setting)
        case .remoteLogin:
            return await parsed(.launchctl, ["print-disabled", "system"], Self.remoteLoginIsOn, for: setting)
        case .wakeForNetwork:
            return await parsed(.pmset, ["-g"], Self.wakesForNetwork, for: setting)
        case .computerName:
            guard let output = await commands.run(.scutil, ["--get", "ComputerName"]), output.status == 0 else { return .unknown(.failed) }
            return .value(.string(output.text.trimmingCharacters(in: .whitespacesAndNewlines)), isDefault: false)
        case .openSettings:
            return .action(done: false)
        case .mouseAcceleration:
            guard let scaling = preferences.value(for: global("com.apple.mouse.scaling"))?.number else {
                return .value(.bool(true), isDefault: true)
            }
            return result(scaling >= 0, for: setting)
        case .disableAutoLogin:
            let user = preferences.value(for: PreferenceKey(domain: "/Library/Preferences/com.apple.loginwindow", key: "autoLoginUser", scope: .system))
            return .action(done: user == nil)
        case .firewallBlockAll:
            return await parsed(.socketfilterfw, ["--getblockall"], Self.blocksAllIncoming, for: setting)
        case .sharingService(let service):
            return await parsed(.launchctl, ["print", "system/\(service.label)"], Self.isLoaded, for: setting)
        case .remoteAppleEvents:
            return await parsed(.launchctl, ["print", "system/com.apple.AEServer"], Self.isLoaded, for: setting)
        case .printerSharing:
            return await parsed(.cupsctl, [], Self.sharesPrinters, for: setting)
        case .contentCaching:
            return await parsed(.assetCacheManager, ["isActivated"], Self.cachesContent, for: setting)
        case .power(let power):
            return await parsed(.pmset, ["-g"], { Self.powerSwitch(power, in: $0) }, for: setting)
        case .mediaSharing:
            let keys = ["home-sharing-enabled", "public-sharing-enabled"]
            let on = keys.contains { preferences.value(for: user("com.apple.amp.mediasharingd", $0))?.matches(.bool(true)) == true }
            return result(on, for: setting)
        case .wifiDNS:
            guard let output = await commands.run(.networksetup, ["-getdnsservers", "Wi-Fi"]) else { return .unknown(.failed) }
            guard let servers = Self.dnsServers(output) else { return .unknown(.unavailable) }
            return .value(.strings(servers), isDefault: servers.isEmpty)
        }
    }

    private func toggle(_ key: PreferenceKey, for setting: Setting) -> Reading {
        guard let stored = preferences.value(for: key) else {
            return setting.macDefault.map { .value($0, isDefault: true) } ?? .notSet
        }
        return result(stored.matches(.bool(true)), for: setting)
    }

    private func stored(_ key: PreferenceKey, for setting: Setting) -> Reading {
        guard let stored = preferences.value(for: key) else {
            return setting.macDefault.map { .value($0, isDefault: true) } ?? .notSet
        }
        return Self.reading(Self.shown(stored, for: setting), for: setting)
    }

    /// A stored value counts as macOS's own when it's the same as the default, written or not.
    static func reading(_ value: Value, for setting: Setting) -> Reading {
        .value(value, isDefault: setting.macDefault?.matches(value) ?? false)
    }

    /// A recipe switch's reading. It counts as macOS's own when it matches the default.
    private func result(_ isOn: Bool, for setting: Setting) -> Reading {
        let value = Value.bool(isOn)
        return .value(value, isDefault: setting.macDefault?.matches(value) ?? false)
    }

    private func parsed(_ tool: Tool, _ arguments: [String], _ parse: (CommandOutput) -> Bool?, for setting: Setting) async -> Reading {
        guard let output = await commands.run(tool, arguments), let isOn = parse(output) else { return .unknown(.failed) }
        return result(isOn, for: setting)
    }

    private func dock(_ key: String) -> PreferenceKey { user("com.apple.dock", key) }
    private func user(_ domain: String, _ key: String) -> PreferenceKey { PreferenceKey(domain: domain, key: key, scope: .user) }
    private func global(_ key: String) -> PreferenceKey { user(PreferenceKey.globalDomain, key) }
    private func host(_ domain: String, _ key: String) -> PreferenceKey { PreferenceKey(domain: domain, key: key, scope: .currentHost) }

    static let controlCenterItems = ["NowPlaying", "Bluetooth", "Sound", "AirDrop", "Display", "FocusModes", "StageManager", "ScreenMirroring"]

    // MARK: Reading command output

    static func firewallIsOn(_ output: CommandOutput) -> Bool? {
        flag(output.text, on: ["enabled"], off: ["disabled"])
    }

    static func stealthModeIsOn(_ output: CommandOutput) -> Bool? {
        flag(output.text, on: ["is on", "enabled"], off: ["is off", "disabled"])
    }

    static func gatekeeperIsOn(_ output: CommandOutput) -> Bool? {
        flag(output.text, on: ["assessments enabled"], off: ["assessments disabled"])
    }

    /// "Firewall has block all state set to enabled." on macOS 27.
    static func blocksAllIncoming(_ output: CommandOutput) -> Bool? {
        guard output.text.contains("block all") else { return nil }
        return flag(output.text, on: ["set to enabled"], off: ["set to disabled"])
    }

    /// A system daemon is on while it's loaded: `launchctl print` succeeds, or fails with 113
    /// (not found) when it's off.
    static func isLoaded(_ output: CommandOutput) -> Bool? {
        switch output.status {
        case 0: true
        case 113: false
        default: nil
        }
    }

    /// `cupsctl` lists its settings, among them _share_printers=0 or 1.
    static func sharesPrinters(_ output: CommandOutput) -> Bool? {
        guard let line = output.text.split(separator: "\n").first(where: { $0.hasPrefix("_share_printers=") }) else { return nil }
        return line.hasSuffix("=1")
    }

    /// "Content caching is activated" or "… is deactivated".
    static func cachesContent(_ output: CommandOutput) -> Bool? {
        if output.text.contains("deactivated") { return false }
        if output.text.contains("activated") { return true }
        return nil
    }

    /// "screenLock delay is immediate", "… is 300 seconds", or "screenLock is off".
    static func locksImmediately(_ output: CommandOutput) -> Bool? {
        guard output.text.contains("screenLock") else { return nil }
        return output.text.contains("immediate")
    }

    /// SSH is on only when launchd lists it as enabled; a new Mac doesn't list it at all.
    static func remoteLoginIsOn(_ output: CommandOutput) -> Bool? {
        guard output.status == 0 else { return nil }
        guard let line = output.text.split(separator: "\n").first(where: { $0.contains("\"com.openssh.sshd\"") }) else { return false }
        return line.contains("enabled") || line.contains("=> false")
    }

    /// The " womp  1" line in `pmset -g`.
    static func wakesForNetwork(_ output: CommandOutput) -> Bool? {
        powerSwitch("womp", in: output)
    }

    /// A " powernap  1" line in `pmset -g`. Nil when this Mac doesn't have the setting.
    static func powerSwitch(_ key: String, in output: CommandOutput) -> Bool? {
        // Intel Macs print some keys in mixed case, like DestroyFVKeyOnStandby.
        guard let line = output.text.split(separator: "\n").first(where: {
            $0.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map { $0.lowercased() } == key.lowercased()
        }) else { return nil }
        return line.split(separator: " ").last == "1"
    }

    /// A power setting, or its value when `pmset` leaves it out.
    static func powerSwitch(_ power: PowerSetting, in output: CommandOutput) -> Bool? {
        powerSwitch(power.rawValue, in: output) ?? (output.status == 0 ? power.whenUnlisted : nil)
    }

    /// `nvram StartupMute` prints %01 when muted, and fails when the chime was never muted.
    static func isStartupMuted(_ output: CommandOutput) -> Bool {
        output.status == 0 && output.text.contains("%01")
    }

    /// The addresses, an empty list for "from the router", or nil when there's no Wi-Fi service.
    static func dnsServers(_ output: CommandOutput) -> [String]? {
        if output.text.contains("aren't any DNS Servers") { return [] }
        let lines = output.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard output.status == 0, !lines.isEmpty, lines.allSatisfy(isAddress) else { return nil }
        return lines
    }

    private static func isAddress(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isHexDigit || $0 == "." || $0 == ":" }
    }

    private static func flag(_ text: String, on: [String], off: [String]) -> Bool? {
        let text = text.lowercased()
        if off.contains(where: text.contains) { return false }
        if on.contains(where: text.contains) { return true }
        return nil
    }

    static func abbreviated(_ path: String, home: String) -> String {
        var path = path.hasPrefix("file://") ? (URL(string: path)?.path ?? path) : path
        if path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path == home || path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

/// Whether Sammy has Full Disk Access. That protected file opens only with it.
nonisolated enum FullDiskAccess {
    static var isGranted: Bool {
        FileHandle(forReadingAtPath: "/Library/Application Support/com.apple.TCC/TCC.db") != nil
    }

    /// Under a result that says nothing was found, when these folders weren't looked in.
    static let notSearched = String(localized: "Desktop, Documents, and Downloads weren't searched, since Sammy doesn't have Full Disk Access.")

    /// Folders in a home that macOS guards. Without Full Disk Access, reading one either stops
    /// to ask for permission (Desktop, Documents, Downloads, other apps' data) or fails.
    static func guardedFolders(home: URL) -> [URL] {
        ["Desktop", "Documents", "Downloads", "Library/Containers", "Library/Group Containers",
         "Library/Mail", "Library/Messages", "Library/Safari"].map { home.appendingPathComponent($0, isDirectory: true) }
    }
}
