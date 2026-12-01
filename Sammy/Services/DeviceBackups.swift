import Foundation

/// One iPhone, iPad, or iPod backup made on this Mac by Finder.
nonisolated struct DeviceBackup: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    let deviceName: String
    /// Like "iPhone15,2".
    let productType: String?
    let osVersion: String?
    let date: Date?
    let isEncrypted: Bool
    let size: Int64

    var kind: String {
        guard let productType else { return String(localized: "Device") }
        if productType.hasPrefix("iPad") { return "iPad" }
        if productType.hasPrefix("iPod") { return "iPod touch" }
        if productType.hasPrefix("iPhone") { return "iPhone" }
        return String(localized: "Device")
    }

    /// "iOS 26.1" or "iPadOS 17.0".
    var system: String? {
        osVersion.map { (kind == "iPad" ? "iPadOS " : "iOS ") + $0 }
    }

    var symbol: String {
        switch kind {
        case "iPad": "ipad"
        case "iPod touch": "ipodtouch"
        default: "iphone"
        }
    }
}

/// Reads the backups Finder keeps in `~/Library/Application Support/MobileSync/Backup`. Only
/// the device's name, model, system version, and the backup's date are read from each; its
/// phone number, serial number, and other details are left alone.
nonisolated enum DeviceBackupReader {
    static let root = URL.homeDirectory.appendingPathComponent("Library/Application Support/MobileSync/Backup")

    nonisolated struct Result: Sendable {
        var backups: [DeviceBackup] = []
        /// The folder exists but couldn't be read, which takes Full Disk Access.
        var needsAccess = false
    }

    @concurrent static func read(root: URL = root) async -> Result {
        var result = Result()
        let folders: [URL]
        do {
            folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            result.needsAccess = true
            return result
        } catch {
            return result
        }
        for folder in folders where (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            if Task.isCancelled { break }
            let info = plist(folder.appendingPathComponent("Info.plist"))
            let manifest = plist(folder.appendingPathComponent("Manifest.plist"))
            // A folder without either isn't a backup.
            guard info != nil || manifest != nil else { continue }
            result.backups.append(DeviceBackup(
                url: folder,
                deviceName: (info?["Device Name"] as? String) ?? (info?["Display Name"] as? String) ?? folder.lastPathComponent,
                productType: info?["Product Type"] as? String,
                osVersion: info?["Product Version"] as? String,
                date: (info?["Last Backup Date"] as? Date) ?? (try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate),
                isEncrypted: (manifest?["IsEncrypted"] as? Bool) ?? false,
                size: DiskScanner.totalSize(folder).size
            ))
        }
        result.backups.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        return result
    }

    /// Backups older than the newest one of the same device, which nothing restores from.
    static func older(in backups: [DeviceBackup]) -> Set<URL> {
        var seen = Set<String>()
        var older = Set<URL>()
        for backup in backups.sorted(by: { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }) {
            let device = backup.deviceName + (backup.productType ?? "")
            if !seen.insert(device).inserted { older.insert(backup.url) }
        }
        return older
    }

    private static func plist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
}
