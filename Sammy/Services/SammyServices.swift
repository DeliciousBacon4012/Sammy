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
        let commands = ProcessRunner()
        let preferences: any PreferencesStore = dryRun ? DryRunPreferences() : SystemPreferences()
        let files: any FileStore = dryRun ? DryRunFiles() : LocalFiles()
        return SammyServices(
            reader: SettingsReader(preferences: preferences, commands: commands, files: files, hasFullDiskAccess: hasAccess()),
            applier: SettingsApplier(preferences: preferences, files: files, commands: commands),
            history: .kept("History", isDryRun: dryRun),
            waiting: .kept("Waiting", isDryRun: dryRun),
            relauncher: SystemRelauncher(commands: commands, isDryRun: dryRun),
            admin: dryRun ? DryRunAdminRunner() : PasswordPromptRunner(),
            restarter: dryRun ? DryRunRestarter() : LoginWindowRestarter(),
            isDryRun: dryRun,
            checkFullDiskAccess: hasAccess
        )
    }
}
