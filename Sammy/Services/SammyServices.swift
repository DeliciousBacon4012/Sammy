import Foundation

/// Everything the window needs to read and change settings, put together once. A dry run
/// reads the real Mac and keeps every change in memory.
nonisolated struct SammyServices: Sendable {
    var reader: SettingsReader
    var applier: SettingsApplier
    var history: HistoryFile
    var relauncher: any AppRelaunching
    var admin: any AdminRunning
    var restarter: any MacRestarting
    var isDryRun: Bool

    static func live(dryRun: Bool) -> SammyServices {
        let commands = ProcessRunner()
        let preferences: any PreferencesStore = dryRun ? DryRunPreferences() : SystemPreferences()
        let files: any FileStore = dryRun ? DryRunFiles() : LocalFiles()
        return SammyServices(
            reader: SettingsReader(preferences: preferences, commands: commands, files: files, hasFullDiskAccess: FullDiskAccess.isGranted),
            applier: SettingsApplier(preferences: preferences, files: files, commands: commands),
            history: dryRun ? HistoryFile(url: nil) : .live(),
            relauncher: SystemRelauncher(commands: commands, isDryRun: dryRun),
            admin: dryRun ? DryRunAdminRunner() : PasswordPromptRunner(),
            restarter: dryRun ? DryRunRestarter() : LoginWindowRestarter(),
            isDryRun: dryRun
        )
    }
}
