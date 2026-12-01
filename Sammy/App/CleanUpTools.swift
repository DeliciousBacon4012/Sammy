import Foundation

/// The Clean Up tools added for Smart Care, passed through the app as one.
@MainActor
final class CleanUpTools {
    let junk: SystemJunkModel

    init(apps: AppsModel) {
        junk = SystemJunkModel(apps: apps)
    }
}
