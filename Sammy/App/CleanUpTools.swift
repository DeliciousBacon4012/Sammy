import Foundation

/// The Clean Up tools added for Smart Care, passed through the app as one.
@MainActor
final class CleanUpTools {
    let junk: SystemJunkModel
    let large: LargeFilesModel
    let duplicates: DuplicatesModel
    let maintenance: MaintenanceModel
    let smartCare: SmartCareModel

    init(apps: AppsModel, orphans: OrphansModel, suspicious: SuspiciousModel, malware: MalwareScanModel, isDryRun: Bool) {
        junk = SystemJunkModel(apps: apps)
        large = LargeFilesModel(apps: apps)
        duplicates = DuplicatesModel(apps: apps)
        maintenance = MaintenanceModel(admin: isDryRun ? DryRunAdminRunner() : PasswordPromptRunner(), commands: ProcessRunner(), isDryRun: isDryRun)
        smartCare = SmartCareModel(junk: junk, suspicious: suspicious, orphans: orphans, large: large, duplicates: duplicates, maintenance: maintenance, malware: malware)
    }
}
