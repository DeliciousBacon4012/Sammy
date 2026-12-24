import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Set once the main window appears, so a notification can open Orphaned Files.
    weak var settings: SettingsModel?
    /// Set once the main window appears. Files that arrive before that wait in `pendingFiles`.
    weak var compress: CompressModel? {
        didSet { if compress != nil, !pendingFiles.isEmpty { openForCompress([]) } }
    }
    /// Set once the main window appears: what quitting would stop.
    var work: RunningWork?
    private var pendingFiles: [URL] = []
    private lazy var menuBarDrop = MenuBarDrop { [weak self] in self?.openForCompress($0) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        HangDetector.startIfWanted()
        UNUserNotificationCenter.current().delegate = self
        // Finder's "Compress with Sammy" calls `compressFiles(_:userData:error:)`.
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        // Off the main thread: closing a disk image can take a second.
        Task.detached(priority: .background) { ArchiveOpener.putAwayLeftovers() }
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

    /// Closing the window leaves Sammy running, so scans, schedules, and alerts go on. The
    /// menu bar icon or the Dock brings the window back; ⌘Q quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        work?.tools.networkWatch.saveBeforeQuitting()
    }

    /// ⌘Q quits at once, unless work is halfway or changes aren't applied yet. Then it asks.
    /// Logging out, restarting, and shutting down never wait for an answer; the changes are saved
    /// and wait for the next launch either way.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !Self.quitCameFromTheSystem, let work else { return .terminateNow }
        let stopped = work.stoppedByQuitting
        let unapplied = work.unapplied
        guard !stopped.isEmpty || unapplied > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = String(localized: "Quit Sammy?")
        var lines: [String] = []
        if !stopped.isEmpty {
            lines.append(String(localized: "Quitting stops \(stopped.formatted(.list(type: .and))) halfway."))
        }
        if unapplied > 0 {
            lines.append(unapplied == 1 ? String(localized: "1 change isn't applied yet. Sammy keeps it for next time.") : String(localized: "\(unapplied) changes aren't applied yet. Sammy keeps them for next time."))
        }
        alert.informativeText = lines.joined(separator: " ")
        alert.addButton(withTitle: String(localized: "Quit"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    /// Logout, shutdown, and restart quit through an Apple event that says why.
    private static var quitCameFromTheSystem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEQuitApplication)
        else { return false }
        // keyAEQuitReason, 'why?': present for logout, shutdown, and restart.
        return event.paramDescriptor(forKeyword: AEKeyword(0x7768_793F)) != nil
    }

    /// Clicking a notification opens its page: leftovers open Orphaned Files, the camera or
    /// microphone opens Camera & Microphone, malware opens Malware Scan, and a new launch job
    /// opens Suspicious Items.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let category = response.notification.request.content.categoryIdentifier
        await MainActor.run {
            switch category {
            case LiveNotifier.mediaCategory: settings?.selection = .media
            case LiveNotifier.malwareCategory: settings?.selection = .malwareScan
            case LiveNotifier.launchJobCategory: settings?.selection = .suspicious
            default: settings?.selection = .orphans
            }
            showMainWindow()
        }
    }

    /// Shown even while Sammy is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    private func showMainWindow() {
        NSApp.activate()
        if let main = NSApp.windows.first(where: \.isMainWindowOfSammy) {
            main.makeKeyAndOrderFront(nil)
        } else {
            // Opening the running app again brings its window back.
            NSWorkspace.shared.open(Bundle.main.bundleURL)
        }
    }
}

extension NSWindow {
    /// Sammy's main window. It's found by its scene's ID, because its title names the page shown.
    var isMainWindowOfSammy: Bool { identifier?.rawValue == "main" }
}
