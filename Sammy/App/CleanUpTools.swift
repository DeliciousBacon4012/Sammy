import Foundation

/// The Clean Up tools added for Smart Care, passed through the app as one.
@MainActor
final class CleanUpTools {
    let junk: SystemJunkModel
    let large: LargeFilesModel
    let duplicates: DuplicatesModel
    let maintenance: MaintenanceModel

    init(apps: AppsModel, isDryRun: Bool) {
        junk = SystemJunkModel(apps: apps)
        large = LargeFilesModel(apps: apps)
        duplicates = DuplicatesModel(apps: apps)
        maintenance = MaintenanceModel(admin: isDryRun ? DryRunAdminRunner() : PasswordPromptRunner(), commands: ProcessRunner(), isDryRun: isDryRun)
    }
}
