import AppKit
import Foundation
import Observation
import Sparkle

/// The app's own updates, through Sparkle's standard controller and windows. It reads the appcast
/// named by `SUFeedURL`, and installs an update only if its DMG is signed with the app's own
/// private key, which `SUPublicEDKey` checks. Sparkle keeps the choices below in the app's defaults itself.
///
/// Only released copies check the real feed. Development builds, test copies (`.dev`, or a
/// dry run), and the tests never do; a test copy given `-<App>DebugFeed <url>` reads that feed instead, for
/// trying an update end to end.
@Observable
final class Updater: NSObject {
    /// Where this copy looks for updates, if anywhere.
    nonisolated enum Feed: Equatable, Sendable {
        case none
        /// `SUFeedURL`, the app's appcast on GitHub.
        case release
        /// A test feed, for test copies only.
        case test(String)

        static func choose(bundleIdentifier: String?, isDebugBuild: Bool, isTesting: Bool, isTestCopy: Bool = false, debugFeed: String?) -> Feed {
            if isTesting { return .none }
            if isTestCopy || bundleIdentifier?.hasSuffix(".dev") == true { return debugFeed.map(Feed.test) ?? .none }
            return isDebugBuild ? .none : .release
        }
    }

    let feed: Feed
    /// False when this copy never checks.
    var isAvailable: Bool { feed != .none }
    /// False while a check or an update is already going on.
    private(set) var canCheck = false
    private(set) var lastChecked: Date?
    /// A version found by a scheduled check while the app was in the background. The menu bar
    /// menu offers it until it's looked at, instead of a window popping up behind other apps.
    private(set) var waitingVersion: String?
    private var checksAutomaticallyValue = false
    private var downloadsAutomaticallyValue = false
    private var intervalValue: TimeInterval = Updater.day

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    static let day: TimeInterval = 86_400
    static let week: TimeInterval = 7 * day
    static let month: TimeInterval = 30 * day

    /// Whether there's a menu bar menu on screen to offer a waiting update in. Without one,
    /// Sparkle shows its own window.
    @ObservationIgnored private let hasMenuBarIcon: () -> Bool

    init(isTestCopy: Bool = false, hasMenuBarIcon: @escaping () -> Bool = { true }) {
        self.hasMenuBarIcon = hasMenuBarIcon
        feed = Feed.choose(
            bundleIdentifier: ThisApp.bundleID,
            isDebugBuild: ThisApp.isDebugBuild,
            isTesting: ThisApp.isTesting,
            isTestCopy: isTestCopy,
            debugFeed: ThisApp.debugValue("Feed")
        )
        super.init()
        guard isAvailable else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        watch(controller.updater)
    }

    /// Whether the app looks for a new version by itself, once per `interval`.
    var checksAutomatically: Bool {
        get { checksAutomaticallyValue }
        set {
            controller?.updater.automaticallyChecksForUpdates = newValue
            read()
        }
    }

    /// Whether a new version is downloaded in the background and installed when the app quits.
    var downloadsAutomatically: Bool {
        get { downloadsAutomaticallyValue }
        set {
            controller?.updater.automaticallyDownloadsUpdates = newValue
            read()
        }
    }

    /// How long between checks.
    var interval: TimeInterval {
        get { intervalValue }
        set {
            controller?.updater.updateCheckInterval = newValue
            read()
        }
    }

    /// Looks now and shows what it finds, even "You're up to date". With an update waiting,
    /// this brings its window to the front.
    func checkNow() {
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    #if DEBUG
    /// A check like the scheduled ones, for trying the menu bar's reminder (`checkInBackground`).
    func checkInBackground() {
        controller?.updater.checkForUpdatesInBackground()
    }
    #endif

    /// Sparkle changes these after a check, or when the settings above change them.
    private func watch(_ updater: SPUUpdater) {
        func onChange<Value>(_ keyPath: KeyPath<SPUUpdater, Value>) -> NSKeyValueObservation {
            updater.observe(keyPath) { [weak self] _, _ in
                Task { @MainActor in self?.read() }
            }
        }
        observations = [
            onChange(\.canCheckForUpdates),
            onChange(\.lastUpdateCheckDate),
            onChange(\.automaticallyChecksForUpdates),
            onChange(\.automaticallyDownloadsUpdates),
            onChange(\.updateCheckInterval),
        ]
        read()
    }

    private func read() {
        guard let updater = controller?.updater else { return }
        if canCheck != updater.canCheckForUpdates { canCheck = updater.canCheckForUpdates }
        if lastChecked != updater.lastUpdateCheckDate { lastChecked = updater.lastUpdateCheckDate }
        if checksAutomaticallyValue != updater.automaticallyChecksForUpdates { checksAutomaticallyValue = updater.automaticallyChecksForUpdates }
        if downloadsAutomaticallyValue != updater.automaticallyDownloadsUpdates { downloadsAutomaticallyValue = updater.automaticallyDownloadsUpdates }
        if intervalValue != updater.updateCheckInterval { intervalValue = updater.updateCheckInterval }
    }
}

extension Updater: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? {
        if case .test(let url) = feed { return url }
        return nil
    }
}

/// An app in the menu bar usually finds an update while another app is in front. Sparkle calls these "gentle reminders": rather than a window behind other
/// apps, the menu bar menu offers the update until it's looked at.
extension Updater: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Sparkle shows the update itself when the app was just opened or is in front.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus || !hasMenuBarIcon()
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if !handleShowingUpdate, !state.userInitiated {
            waitingVersion = update.displayVersionString
        }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        waitingVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        waitingVersion = nil
    }
}
