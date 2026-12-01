import AppKit
import Observation
import OSLog
import Photos
import UserNotifications

/// What the welcome checks, read again while it's open: when Sammy comes back to the front,
/// and every 1.5 seconds while anything is still missing, so a switch turned on in System
/// Settings shows up without a click.
@Observable
final class WelcomeChecklist {
    let loginItem: LoginItem
    private(set) var hasFullDiskAccess = FullDiskAccess.isGranted
    /// Read from macOS's permission list, which only Full Disk Access can open; nil until then.
    private(set) var hasAppManagement: Bool?
    private(set) var notifications: UNAuthorizationStatus = .notDetermined
    private(set) var photos = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    let isAdministrator = SystemStatus.currentUserIsAdministrator()
    /// Set once the person went to turn on Full Disk Access, so coming back without it suggests
    /// reopening Sammy, which some Macs need before it takes effect.
    private(set) var askedForFullDiskAccess = false

    @ObservationIgnored private let isDryRun: Bool

    init(loginItem: LoginItem, isDryRun: Bool) {
        self.loginItem = loginItem
        self.isDryRun = isDryRun
    }

    var notificationsAllowed: Bool { notifications == .authorized || notifications == .provisional }
    var notificationsNotAsked: Bool { notifications == .notDetermined }
    var photosAllowed: Bool { photos == .authorized || photos == .limited }
    var photosNotAsked: Bool { photos == .notDetermined }
    var startsAtLogin: Bool { loginItem.isEnabled && !loginItem.needsApproval }
    /// Full Disk Access is on in System Settings but Sammy still can't see it.
    var suggestsReopening: Bool { askedForFullDiskAccess && !hasFullDiskAccess }

    /// Nothing left to turn on, so there's nothing to watch for. Photos is up to you.
    var isComplete: Bool {
        hasFullDiskAccess && hasAppManagement == true && notificationsAllowed && startsAtLogin
    }

    /// Reads every row again.
    func refresh() async {
        let access = FullDiskAccess.isGranted
        if access != hasFullDiskAccess { hasFullDiskAccess = access }
        let management = access ? await Self.readAppManagement() : nil
        if management != hasAppManagement { hasAppManagement = management }
        let notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if notifications != self.notifications { self.notifications = notifications }
        let photos = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if photos != self.photos { self.photos = photos }
        loginItem.refresh()
    }

    /// Checks every 1.5 seconds until nothing is missing or the welcome closes.
    func watch() async {
        while !Task.isCancelled {
            await refresh()
            if isComplete { return }
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    /// Whether macOS's list says Sammy may change apps. Nil when the list can't be read.
    @concurrent private static func readAppManagement() async -> Bool? {
        guard let grants = await PermissionsReader().read() else { return nil }
        let id = Bundle.main.bundleIdentifier ?? ""
        return grants.contains { $0.permission == .appManagement && $0.client == id && $0.isAllowed }
    }

    // MARK: Actions

    func allowFullDiskAccess() {
        askedForFullDiskAccess = true
        Self.openPrivacy(.fullDiskAccess)
    }

    func allowAppManagement() {
        Self.openPrivacy(.appManagement)
    }

    func allowNotifications() async {
        guard notificationsNotAsked else { return Self.openSettings("x-apple.systempreferences:com.apple.Notifications-Settings.extension") }
        guard !isDryRun else { return Log.app.info("Dry run: would ask to send notifications") }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await refresh()
    }

    func allowPhotos() async {
        guard photosNotAsked else { return Self.openPrivacy(.photos) }
        guard !isDryRun else { return Log.app.info("Dry run: would ask for Photos") }
        photos = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// Opens a second copy of Sammy and quits this one, so a permission that needs a fresh start
    /// takes effect. Quitting still asks first while a scan is running.
    func reopen() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = CommandLine.arguments.dropFirst().map(\.self)
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    private static func openPrivacy(_ permission: Permission) {
        if let url = permission.settingsURL { NSWorkspace.shared.open(url) }
    }

    private static func openSettings(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}
