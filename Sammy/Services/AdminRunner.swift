import Foundation
import OSLog

nonisolated enum AdminError: LocalizedError, Equatable {
    /// The password dialog was closed with Cancel.
    case canceled
    case failed

    var errorDescription: String? {
        switch self {
        case .canceled: String(localized: "The administrator password wasn't entered.")
        case .failed: String(localized: "macOS couldn't run the changes as an administrator.")
        }
    }
}

/// Runs admin changes as root, asking for an administrator password once per batch.
nonisolated protocol AdminRunning: Sendable {
    /// Each step is one setting's commands. Returns whether each step worked.
    func run(_ steps: [[AdminCommand]], prompt: String) async throws -> [Bool]
}

/// The standard macOS administrator dialog, through AppleScript's `do shell script … with
/// administrator privileges`. From a Standard account, it asks for an admin's name and password.
nonisolated struct PasswordPromptRunner: AdminRunning {
    /// Waits as long as someone might take to type a password.
    var commands: any CommandRunning = ProcessRunner(timeout: .seconds(600))

    func run(_ steps: [[AdminCommand]], prompt: String) async throws -> [Bool] {
        let script = AdminScript.appleScript(shell: AdminScript.shell(steps), prompt: prompt)
        guard let output = await commands.run(.osascript, ["-e", script]) else { throw AdminError.failed }
        guard output.status == 0 else {
            // -128 is AppleScript's "User canceled."
            throw output.text.contains("-128") ? AdminError.canceled : AdminError.failed
        }
        return AdminScript.results(output.text, count: steps.count)
    }
}

/// For `-SammyDryRun 1`: logs the script it would run, never asks for a password, and reports
/// every step as done.
nonisolated struct DryRunAdminRunner: AdminRunning {
    func run(_ steps: [[AdminCommand]], prompt: String) async throws -> [Bool] {
        Log.apply.info("Dry run: would ask \"\(prompt, privacy: .public)\" and run as root:\n\(AdminScript.shell(steps), privacy: .public)")
        return Array(repeating: true, count: steps.count)
    }
}
