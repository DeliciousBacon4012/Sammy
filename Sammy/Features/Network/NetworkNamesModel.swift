import Foundation
import Observation

/// This Mac's names on a network, with a generic name in one click and Restore. Each change
/// asks for an administrator password and, unlike a new address, stays after a restart, so the
/// names it replaced are kept until Restore puts them back. A dry run keeps the new names in
/// memory and changes nothing.
@Observable
final class NetworkNamesModel {
    private(set) var names: NetworkNames?
    private(set) var isChanging = false
    var errorMessage: String?
    /// The names before Sammy's first change, until Restore puts them back.
    private(set) var original: NetworkNames?

    @ObservationIgnored private let commands: any CommandRunning
    @ObservationIgnored private let admin: any AdminRunning
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let isDryRun: Bool
    /// How long macOS gets to settle before the names are read back.
    @ObservationIgnored var verifyDelay: Duration = .seconds(1)
    @ObservationIgnored var isLaptop = ComputerNames.isLaptop
    @ObservationIgnored var makeName: (_ isLaptop: Bool, _ current: String) -> String = ComputerNames.generic
    /// A dry run's pretend names.
    @ObservationIgnored private var pretend: NetworkNames?

    private static let originalKey = "network.originalNames"

    init(commands: any CommandRunning, admin: any AdminRunning, defaults: UserDefaults = .standard, isDryRun: Bool) {
        self.commands = commands
        self.admin = admin
        self.defaults = defaults
        self.isDryRun = isDryRun
        if !isDryRun {
            original = defaults.data(forKey: Self.originalKey).flatMap { try? JSONDecoder().decode(NetworkNames.self, from: $0) }
        }
    }

    func read() async {
        if let pretend {
            names = pretend
            return
        }
        guard let computer = await value(of: "ComputerName"), let local = await value(of: "LocalHostName") else {
            names = nil
            return
        }
        names = NetworkNames(computer: computer, local: local, host: await value(of: "HostName"))
    }

    /// Restore is offered while Sammy's name is in place of the one before.
    var canRestore: Bool {
        guard let original, let names else { return false }
        return original.computer != names.computer || original.local != names.local
    }

    /// A generic name for this kind of Mac, never the one it has.
    func genericName() -> String {
        makeName(isLaptop, names?.computer ?? "")
    }

    /// Calls the Mac by a generic name: the computer name, the local name made from it, and the
    /// hostname too when one is set.
    func useGeneric(_ name: String) async {
        guard let current = names else { return }
        let local = AdminCommand.localHostName(from: name)
        let new = NetworkNames(computer: name, local: local, host: current.host == nil ? nil : local)
        await change(to: new, prompt: String(localized: "Sammy wants to change this Mac's name.")) {
            if self.original == nil { self.keepOriginal(current) }
        }
    }

    /// Puts back the names from before Sammy's first change.
    func restore() async {
        guard let original else { return }
        await change(to: original, prompt: String(localized: "Sammy wants to restore this Mac's name.")) {
            self.keepOriginal(nil)
        }
    }

    /// Runs the change, calls `done` once the password is accepted, and reads the names back.
    private func change(to new: NetworkNames, prompt: String, done: () -> Void) async {
        // These go into a root script, so they're checked first.
        guard !isChanging, ComputerNames.isValid(new) else { return }
        isChanging = true
        defer { isChanging = false }
        var steps: [AdminCommand] = [.computerName(new.computer, localHostName: new.local)]
        if let host = new.host { steps.append(.hostName(host)) }
        do {
            guard try await admin.run([steps], prompt: prompt).first == true else {
                errorMessage = String(localized: "macOS didn't change the name.")
                return
            }
        } catch {
            // Canceling the password dialog changes nothing, which needs no message.
            if (error as? AdminError) != .canceled { errorMessage = error.localizedDescription }
            return
        }
        done()
        if isDryRun {
            pretend = new
        } else {
            try? await Task.sleep(for: verifyDelay)
        }
        await read()
        // macOS adds "-2" and so on to the local name when another device on the network has it.
        guard let now = names, now.computer == new.computer, now.local == new.local || now.local.hasPrefix(new.local + "-") else {
            errorMessage = String(localized: "macOS didn't keep the new name.")
            return
        }
    }

    private func keepOriginal(_ names: NetworkNames?) {
        original = names
        guard !isDryRun else { return }
        if let names, let data = try? JSONEncoder().encode(names) {
            defaults.set(data, forKey: Self.originalKey)
        } else {
            defaults.removeObject(forKey: Self.originalKey)
        }
    }

    /// One name from `scutil`, or nil when it isn't set.
    private func value(of key: String) async -> String? {
        guard let output = await commands.run(.scutil, ["--get", key]), output.status == 0 else { return nil }
        let text = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
