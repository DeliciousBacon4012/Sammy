import Foundation

/// The Clean Up tools added for Smart Care, passed through the app as one.
@MainActor
final class CleanUpTools {
    let junk: SystemJunkModel
    let large: LargeFilesModel
    let duplicates: DuplicatesModel

    init(apps: AppsModel) {
        junk = SystemJunkModel(apps: apps)
        large = LargeFilesModel(apps: apps)
        duplicates = DuplicatesModel(apps: apps)
    }
}
