import Foundation

/// What Sammy is busy with: scans, reads, and jobs that go on after you click another section.
/// The sidebar marks those pages, and quitting asks first while any of it would be lost.
@MainActor
struct RunningWork {
    let settings: SettingsModel
    let apps: AppsModel
    let updates: UpdatesModel
    let orphans: OrphansModel
    let developer: DeveloperFilesModel
    let plugins: PluginsModel
    let packages: PackagesModel
    let diskMap: DiskMapModel
    let icloud: ICloudDriveModel
    let backups: DeviceBackupsModel
    let photos: PhotosCleanupModel
    let network: NetworkIdentityModel
    let wifi: WiFiNetworksModel
    let listening: ListeningAppsModel
    let lockDown: LockDownModel
    let traces: TracesModel
    let startup: StartupItemsModel
    let permissions: PermissionsModel
    let compress: CompressModel
    let scrub: ScrubModel
    let blur: ScrubModel
    let transcribe: TranscribeModel
    let translate: TranslateModel
    let searchable: SearchableModel
    let cutOut: CutOutModel
    let suspicious: SuspiciousModel
    let malware: MalwareScanModel
    let verify: VerifyModel
    let tools: CleanUpTools

    func isBusy(_ page: SettingsModel.SidebarItem) -> Bool {
        states.contains { $0.page == page && $0.isBusy }
    }

    /// Work that quitting would stop halfway, by page name. Reading a list again is cheap, so
    /// only work that takes a while or changes files counts.
    var stoppedByQuitting: [String] {
        let long: [(SettingsModel.SidebarItem, Bool)] = [
            (.malwareScan, malware.isScanning),
            (.suspicious, suspicious.isScanning),
            (.diskMap, diskMap.isScanning),
            (.compress, compress.isCompressing),
            (.scrub, scrub.isWorking),
            (.blur, blur.isWorking),
            (.transcribe, transcribe.isWorking || transcribe.isInstalling),
            (.translate, translate.isWorking),
            (.searchable, searchable.isWorking),
            (.cutOut, cutOut.isWorking),
            (.photos, photos.isFindingDuplicates || photos.isFindingSimilar || photos.isDeleting),
            (.icloud, icloud.isFindingDuplicates),
            (.apps, apps.isRemoving),
            (.traces, traces.isWiping),
            (.lockDown, lockDown.isRunning),
            (.network, network.isBusy),
            (.wifiNetworks, wifi.isForgetting),
        ]
        var names = long.filter(\.1).map { $0.0.pageTitle }
        if settings.isApplyingAdmin { names.append(String(localized: "Changes being applied")) }
        return names
    }

    /// Changes the Mac doesn't have yet. They're kept for next time.
    var unapplied: Int { settings.unappliedCount }

    private var states: [(page: SettingsModel.SidebarItem, isBusy: Bool)] {
        [
            (.apps, apps.isScanning || apps.isFindingLeftovers || apps.isRemoving),
            (.updates, updates.isFinding || updates.isChecking),
            (.orphans, orphans.isFinding),
            (.developer, developer.isFinding),
            (.plugins, plugins.isFinding),
            (.packages, packages.isFinding),
            (.diskMap, diskMap.isScanning || diskMap.isReadingSystemData),
            (.icloud, icloud.isReading || icloud.isFindingDuplicates),
            (.backups, backups.isReading),
            (.photos, photos.isReading || photos.isFindingDuplicates || photos.isFindingSimilar || photos.isDeleting),
            (.network, network.isBusy),
            (.wifiNetworks, wifi.isReading || wifi.isForgetting),
            (.listening, listening.isReading),
            (.lockDown, lockDown.isRunning),
            (.traces, traces.isWiping),
            (.startup, startup.isReading),
            (.permissions, permissions.isReading),
            (.compress, compress.isCompressing),
            (.scrub, scrub.isWorking),
            (.blur, blur.isWorking),
            (.transcribe, transcribe.isWorking || transcribe.isInstalling),
            (.translate, translate.isWorking),
            (.searchable, searchable.isWorking),
            (.cutOut, cutOut.isWorking),
            (.suspicious, suspicious.isScanning),
            (.malwareScan, malware.isScanning),
            (.verify, verify.isReading),
            (.systemJunk, tools.junk.isFinding),
            (.largeFiles, tools.large.isFinding),
            (.duplicates, tools.duplicates.isFinding),
            (.maintenance, tools.maintenance.isRunning),
            (.smartCare, tools.smartCare.isScanning),
        ]
    }
}

extension SettingsModel.SidebarItem {
    /// The page's name, as the sidebar shows it.
    var pageTitle: String {
        switch self {
        case .all: String(localized: "All Settings")
        case .group(let group): group.title
        case .category(let category): category.title
        case .apps: String(localized: "Applications")
        case .orphans: String(localized: "Orphaned Files")
        case .developer: String(localized: "Developer Files")
        case .plugins: String(localized: "Plug-ins")
        case .packages: String(localized: "Installer Packages")
        case .diskMap: String(localized: "Disk Map")
        case .icloud: String(localized: "iCloud Drive")
        case .backups: String(localized: "Device Backups")
        case .photos: String(localized: "Photos")
        case .updates: String(localized: "App Updates")
        case .network: String(localized: "Network Identity")
        case .wifiNetworks: String(localized: "Wi-Fi Networks")
        case .media: String(localized: "Camera & Microphone")
        case .listening: String(localized: "Listening Apps")
        case .lockDown: String(localized: "Lock Down")
        case .traces: String(localized: "Wipe Traces")
        case .startup: String(localized: "Startup Items")
        case .permissions: String(localized: "App Permissions")
        case .compress: String(localized: "Compress")
        case .scrub: String(localized: "Remove Details")
        case .blur: String(localized: "Blur Details")
        case .transcribe: String(localized: "Transcribe")
        case .translate: String(localized: "Translate")
        case .searchable: String(localized: "Make Searchable")
        case .cutOut: String(localized: "Cut Out Subject")
        case .suspicious: String(localized: "Suspicious Items")
        case .malwareScan: String(localized: "Malware Scan")
        case .processes: String(localized: "Processes")
        case .verify: String(localized: "Verify Download")
        case .systemJunk: String(localized: "System Junk")
        case .largeFiles: String(localized: "Large & Old Files")
        case .duplicates: String(localized: "Duplicates")
        case .maintenance: String(localized: "Maintenance")
        case .smartCare: String(localized: "Smart Care")
        case .setUp: String(localized: "Set Up This Mac")
        }
    }
}
