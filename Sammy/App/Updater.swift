import AppKit
import Sparkle
import SwiftUI

/// Sammy's own updates, through Sparkle. It reads the appcast named by `SUFeedURL`, and installs
/// an update only if it carries a signature made with Sammy's private key, which `SUPublicEDKey`
/// checks. Sparkle keeps the choices below in Sammy's defaults itself.
///
/// Dry runs and the tests never check: they'd reach the real feed. `-SammyDebugFeed <url>` in a
/// dry run points Sparkle at a local appcast instead, for trying an update end to end.
@MainActor
@Observable
final class Updater: NSObject, SPUUpdaterDelegate {
    /// False when this copy never checks: a dry run without a debug feed, or the tests.
    let isAvailable: Bool
    /// False while a check or an update is already going on.
    private(set) var canCheck = false
    private(set) var lastChecked: Date?
    private var checksAutomaticallyValue = false
    private var downloadsAutomaticallyValue = false
    private var intervalValue: TimeInterval = Updater.day

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private nonisolated let debugFeed: String?

    static let day: TimeInterval = 86_400
    static let week: TimeInterval = 7 * day
    static let month: TimeInterval = 30 * day

    init(isDryRun: Bool) {
        let environment = ProcessInfo.processInfo.environment
        let isTesting = environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil
        debugFeed = isDryRun ? UserDefaults.standard.string(forKey: "SammyDebugFeed") : nil
        isAvailable = !isTesting && (!isDryRun || debugFeed != nil)
        super.init()
        guard isAvailable else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        watch(controller.updater)
    }

    /// Whether Sammy looks for a new version by itself, once per `interval`.
    var checksAutomatically: Bool {
        get { checksAutomaticallyValue }
        set {
            controller?.updater.automaticallyChecksForUpdates = newValue
            read()
        }
    }

    /// Whether a new version is downloaded and installed when Sammy quits, without asking.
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

    /// Looks now and shows what it finds, even "You're up to date".
    func checkNow() {
        controller?.checkForUpdates(nil)
    }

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
        canCheck = updater.canCheckForUpdates
        lastChecked = updater.lastUpdateCheckDate
        checksAutomaticallyValue = updater.automaticallyChecksForUpdates
        downloadsAutomaticallyValue = updater.automaticallyDownloadsUpdates
        intervalValue = updater.updateCheckInterval
    }

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        debugFeed
    }
}

/// Sammy › Check for Updates…, under About Sammy.
struct CheckForUpdatesButton: View {
    let updater: Updater

    var body: some View {
        Button("Check for Updates…") { updater.checkNow() }
            .disabled(!updater.isAvailable || !updater.canCheck)
    }
}
