import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Set once the main window appears, so a notification can open Orphaned Files.
    weak var settings: SettingsModel?
    /// Set once the main window appears. Files that arrive before that wait in `pendingFiles`.
    weak var compress: CompressModel? {
        didSet { if compress != nil, !pendingFiles.isEmpty { openForCompress([]) } }
    }
    private var pendingFiles: [URL] = []
    private lazy var menuBarDrop = MenuBarDrop { [weak self] in self?.openForCompress($0) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        // Finder's "Compress with Sammy" calls `compressFiles(_:userData:error:)`.
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
    }

    /// Files dropped on the Dock icon or opened with Sammy go to Compress.
    func application(_ application: NSApplication, open urls: [URL]) {
        openForCompress(urls)
    }

    /// The "Compress with Sammy" service, from Finder's Services menu.
    @objc func compressFiles(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        openForCompress(urls)
    }

    /// Lets files dropped on the menu bar icon go to Compress, once the icon is showing.
    /// Returns whether it does now.
    func watchMenuBarIconForDrops() -> Bool {
        menuBarDrop.attach()
        return menuBarDrop.isAttached
    }

    /// Adds `urls` to Compress and shows it, or keeps them until the window is up.
    private func openForCompress(_ urls: [URL]) {
        guard let compress, let settings else {
            pendingFiles += urls
            return
        }
        compress.add(pendingFiles + urls)
        pendingFiles = []
        settings.selection = .compress
        showMainWindow()
    }

    /// With the menu bar icon showing, closing the window leaves Sammy running there.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !AppPreference.showsMenuBarIconNow
    }

    /// Clicking a leftovers notification opens Orphaned Files; a camera or microphone one opens
    /// Camera & Microphone.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let isMedia = response.notification.request.content.categoryIdentifier == LiveNotifier.mediaCategory
        await MainActor.run {
            if isMedia {
                settings?.selection = .media
                showMainWindow()
            } else {
                showOrphans()
            }
        }
    }

    /// Shown even while Sammy is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    private func showOrphans() {
        settings?.selection = .orphans
        showMainWindow()
    }

    private func showMainWindow() {
        NSApp.activate()
        if let main = NSApp.windows.first(where: { $0.title == "Sammy" && $0.styleMask.contains(.titled) }) {
            main.makeKeyAndOrderFront(nil)
        } else {
            // Opening the running app again brings its window back.
            NSWorkspace.shared.open(Bundle.main.bundleURL)
        }
    }
}
