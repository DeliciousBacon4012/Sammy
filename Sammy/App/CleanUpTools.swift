import Foundation

/// The Clean Up tools added for Smart Care, passed through the app as one.
@MainActor
final class CleanUpTools {
    let junk: SystemJunkModel
    let large: LargeFilesModel
    let duplicates: DuplicatesModel
    let maintenance: MaintenanceModel
    let smartCare: SmartCareModel
    let quarantine: QuarantineModel
    let watch: FolderWatchModel
    let processes: ProcessesModel
    let networkWatch: NetworkWatchModel

    init(apps: AppsModel, orphans: OrphansModel, suspicious: SuspiciousModel, malware: MalwareScanModel, isDryRun: Bool) {
        junk = SystemJunkModel(apps: apps)
        large = LargeFilesModel(apps: apps, saved: .kept("LargeFiles", isDryRun: isDryRun))
        duplicates = DuplicatesModel(apps: apps, saved: .kept("Duplicates", isDryRun: isDryRun))
        maintenance = MaintenanceModel(admin: isDryRun ? DryRunAdminRunner() : PasswordPromptRunner(), commands: ProcessRunner(), isDryRun: isDryRun)
        quarantine = QuarantineModel(folder: isDryRun ? Quarantine.dryRunFolder : Quarantine.folder,
                                     admin: isDryRun ? DryRunAdminRunner() : PasswordPromptRunner(), commands: ProcessRunner(), isDryRun: isDryRun)
        processes = ProcessesModel(isDryRun: isDryRun)
        networkWatch = NetworkWatchModel(file: isDryRun ? NetworkWatchModel.dryRunFile : NetworkWatchModel.liveFile)
        watch = FolderWatchModel(
            notifier: isDryRun ? DryRunNotifier() as any ProtectionNotifying : LiveNotifier(),
            rules: { [weak malware] in
                guard let malware else { throw CancellationError() }
                return try await malware.compiledRules()
            },
            // A new launch job shows in Suspicious Items at once, if it's been scanned.
            afterNewJob: { [weak suspicious] in
                guard let suspicious, suspicious.hasScanned, !suspicious.isScanning else { return }
                Task { await suspicious.scan() }
            }
        )
        smartCare = SmartCareModel(junk: junk, suspicious: suspicious, orphans: orphans, large: large, duplicates: duplicates, maintenance: maintenance, malware: malware)
    }
}
