import Foundation
import Observation

/// Clean Up › Device Backups: the iPhone and iPad backups on this Mac, to move old ones to the
/// Trash.
@Observable
final class DeviceBackupsModel {
    private(set) var backups: [DeviceBackup]?
    private(set) var needsAccess = false
    private(set) var isReading = false
    var errorMessage: String?

    @ObservationIgnored private let root: URL
    @ObservationIgnored private let trash: any Trashing
    @ObservationIgnored private var task: Task<Void, Never>?

    init(root: URL = DeviceBackupReader.root, trash: any Trashing = LiveTrash()) {
        self.root = root
        self.trash = trash
    }

    /// Older backups of a device that has a newer one.
    var older: Set<URL> { DeviceBackupReader.older(in: backups ?? []) }
    var size: Int64 { (backups ?? []).reduce(0) { $0 + $1.size } }

    func read() {
        guard !isReading else { return }
        isReading = true
        task = Task {
            let result = await DeviceBackupReader.read(root: root)
            backups = result.backups
            needsAccess = result.needsAccess
            isReading = false
        }
    }

    func waitUntilRead() async {
        await task?.value
    }

    func moveToTrash(_ backup: DeviceBackup) {
        do {
            _ = try trash.trash(backup.url)
            backups?.removeAll { $0.id == backup.id }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
