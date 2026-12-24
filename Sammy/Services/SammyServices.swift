import Foundation

/// Everything the window needs to read and change settings, put together once. A dry run
/// reads the real Mac and keeps every change in memory.
nonisolated struct SammyServices: Sendable {
    var reader: SettingsReader
    var applier: SettingsApplier
    var history: HistoryFile
    var waiting = WaitingFile(url: nil)
    var relauncher: any AppRelaunching
    var admin: any AdminRunning
    var restarter: any MacRestarting
    var isDryRun: Bool
    /// Checks Full Disk Access again before each read, so turning it on in System Settings
    /// shows as soon as Sammy comes back to the front. Nil keeps the reader's answer.
    var checkFullDiskAccess: (@Sendable () -> Bool)? = nil

    static func live(dryRun: Bool) -> SammyServices {
        var hasAccess: @Sendable () -> Bool = { FullDiskAccess.isGranted }
        #if DEBUG
        // `-SammyDebugNoFullDiskAccess 1` reads a dry run as if Full Disk Access were off.
        if dryRun, UserDefaults.standard.bool(forKey: "SammyDebugNoFullDiskAccess") { hasAccess = { false } }
        #endif
        var lists: (history: HistoryFile, waiting: WaitingFile) = dryRun
            ? (HistoryFile(url: nil), WaitingFile(url: nil))
            : (.live("History"), .live("Waiting"))
        #if DEBUG
        // `-SammyDebugLists <folder>` keeps a dry run's History and Waiting there, so quitting and
        // opening it again can be tried.
        if dryRun, let folder = UserDefaults.standard.string(forKey: "SammyDebugLists").map({ URL(fileURLWithPath: $0) }) {
            lists = (HistoryFile(url: folder.appendingPathComponent("History.json")), WaitingFile(url: folder.appendingPathComponent("Waiting.json")))
        }
        #endif
        let commands = ProcessRunner()
        let preferences: any PreferencesStore = dryRun ? DryRunPreferences() : SystemPreferences()
        let files: any FileStore = dryRun ? DryRunFiles() : LocalFiles()
        return SammyServices(
            reader: SettingsReader(preferences: preferences, commands: commands, files: files, hasFullDiskAccess: hasAccess()),
            applier: SettingsApplier(preferences: preferences, files: files, commands: commands),
            history: lists.history,
            waiting: lists.waiting,
            relauncher: SystemRelauncher(commands: commands, isDryRun: dryRun),
            admin: dryRun ? DryRunAdminRunner() : PasswordPromptRunner(),
            restarter: dryRun ? DryRunRestarter() : LoginWindowRestarter(),
            isDryRun: dryRun,
            checkFullDiskAccess: hasAccess
        )
    }
}
