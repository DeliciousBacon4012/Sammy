import AppKit
import Observation
import OSLog

/// Encrypted DNS: which service's profile is installed, and handing macOS a new one. Only the
/// user can approve or remove a profile, in System Settings, so Sammy opens that page.
@Observable
final class EncryptedDNSModel {
    private(set) var installed: EncryptedDNS?
    private(set) var hasRead = false
    /// The service whose profile is waiting in System Settings.
    private(set) var waiting: EncryptedDNS?
    var choice: EncryptedDNS = .quad9
    var errorMessage: String?

    @ObservationIgnored private let commands: any CommandRunning
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let open: (URL) -> Bool

    static let settingsPage = URL(string: "x-apple.systempreferences:com.apple.Profiles-Settings.extension")

    init(commands: any CommandRunning, isDryRun: Bool, folder: URL = FileManager.default.temporaryDirectory, open: ((URL) -> Bool)? = nil) {
        self.commands = commands
        self.folder = folder
        self.open = open ?? { url in
            guard !isDryRun else {
                Log.apply.info("Dry run: would open \(url.lastPathComponent, privacy: .public)")
                return true
            }
            return NSWorkspace.shared.open(url)
        }
    }

    func read() async {
        guard let output = await commands.run(.systemProfiler, ["SPConfigurationProfileDataType", "-json"]), output.status == 0 else { return }
        let found = EncryptedDNS.installed(fromSystemProfiler: output.text)
        if !hasRead, let found { choice = found }
        installed = found
        if found == waiting { waiting = nil }
        hasRead = true
    }

    /// Hands macOS the chosen service's profile, then shows the page where it waits for approval.
    func setUp() {
        do {
            let url = folder.appendingPathComponent("Encrypted DNS (\(choice.title)).mobileconfig")
            try choice.profile().write(to: url, options: .atomic)
            guard open(url) else { throw CocoaError(.fileReadUnknown) }
            waiting = choice
            showInSettings()
        } catch {
            errorMessage = String(localized: "macOS didn't take the profile. Try again.")
        }
    }

    func showInSettings() {
        if let page = Self.settingsPage { _ = open(page) }
    }
}
