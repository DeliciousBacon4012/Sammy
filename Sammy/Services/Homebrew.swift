import AppKit
import Foundation

/// A Homebrew cask with a newer version in Homebrew's list.
nonisolated struct CaskUpdate: Identifiable, Hashable, Sendable {
    var id: String { token }
    /// Like "firefox".
    let token: String
    let installed: String
    let current: String
}

/// Asks Homebrew which casks are out of date. Homebrew isn't updated first and sends nothing:
/// the answer comes from its list as of its last `brew update`.
nonisolated enum Homebrew {
    static let environment = [
        "HOMEBREW_NO_AUTO_UPDATE": "1",
        "HOMEBREW_NO_ANALYTICS": "1",
        "HOMEBREW_NO_ENV_HINTS": "1",
        "HOMEBREW_NO_COLOR": "1",
    ]

    /// Homebrew can take a while to load its list.
    static let runner = ProcessRunner(timeout: .seconds(60), environment: environment)

    /// Where Homebrew is installed, if it is.
    static var installed: Tool? {
        [Tool.brew, .brewIntel].first { FileManager.default.isExecutableFile(atPath: $0.rawValue) }
    }

    /// Nil when Homebrew didn't answer with a list.
    static func outdatedCasks(_ tool: Tool, commands: any CommandRunning) async -> [CaskUpdate]? {
        guard let output = await commands.run(tool, ["outdated", "--cask", "--json=v2"]) else { return nil }
        return parse(output.text)
    }

    /// `brew outdated --json=v2`. Warnings may come before or after the JSON.
    static func parse(_ text: String) -> [CaskUpdate]? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let json = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any],
              let casks = json["casks"] as? [[String: Any]]
        else { return nil }
        return casks.compactMap { cask in
            guard let token = cask["name"] as? String, let current = cask["current_version"] as? String else { return nil }
            let installed = (cask["installed_versions"] as? [String])?.last ?? ""
            return CaskUpdate(token: token, installed: installed, current: current)
        }
        .sorted { $0.token < $1.token }
    }
}

nonisolated extension Homebrew {
    /// Downloads can be big and slow.
    static let installRunner = ProcessRunner(timeout: .seconds(900), environment: environment)

    /// The app a cask installs, from `brew info --cask --json=v2`. Nil for casks that install
    /// something else, like an installer package, which Sammy can't check the same way.
    static func appName(fromInfo text: String) -> String? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let json = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any],
              let cask = (json["casks"] as? [[String: Any]])?.first,
              let artifacts = cask["artifacts"] as? [[String: Any]]
        else { return nil }
        for artifact in artifacts {
            if let app = (artifact["app"] as? [Any])?.first as? String, app.hasSuffix(".app") { return app }
        }
        return nil
    }

    /// Homebrew replaces an app even while it's running, which can break it or lose work.
    @Sendable static func isOpen(_ app: URL) -> Bool {
        let path = app.resolvingSymlinksInPath().standardizedFileURL.path
        return NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == path }
    }

    /// Downloads the cask's update into Homebrew's cache, checks the app in it against the
    /// installed one the same way as Sparkle updates, and only then lets Homebrew install it.
    @concurrent static func upgrade(_ cask: CaskUpdate, tool: Tool, commands: any CommandRunning, applications: URL, unpack: any CommandRunning, facts: @Sendable (URL) -> UpdateFacts,
                                    isOpen: @Sendable (URL) -> Bool = Homebrew.isOpen) async -> InstallOutcome {
        guard let info = await commands.run(tool, ["info", "--cask", "--json=v2", cask.token]), let appName = appName(fromInfo: info.text) else {
            return .failed(String(localized: "Sammy can only check casks that install an app."))
        }
        let installed = applications.appendingPathComponent(appName)
        guard FileManager.default.fileExists(atPath: installed.path) else {
            return .failed(String(localized: "Sammy couldn't find \(appName) in Applications."))
        }
        let name = (appName as NSString).deletingPathExtension
        guard !isOpen(installed) else { return .failed(String(localized: "\(name) is open. Quit it, then update it.")) }
        guard let fetch = await commands.run(tool, ["fetch", "--cask", cask.token]), fetch.status == 0 else {
            return .failed(String(localized: "Homebrew couldn't download the update."))
        }
        guard let cache = await commands.run(tool, ["--cache", "--cask", cask.token]),
              let path = cache.text.split(separator: "\n").last.map({ String($0).trimmingCharacters(in: .whitespaces) }), path.hasPrefix("/")
        else { return .failed(String(localized: "Homebrew didn't say where it saved the update.")) }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("Sammy Update \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        guard let new = await UpdateVerifier.unpack(URL(fileURLWithPath: path), into: work, appName: (appName as NSString).deletingPathExtension, commands: unpack) else {
            return .failed(String(localized: "Sammy couldn't find the app in the download."))
        }
        let problems = UpdateVerifier.problems(new: facts(new), installed: facts(installed))
        guard problems.isEmpty else { return .blocked(problems) }
        // The download can take a while, and it may have been opened meanwhile.
        guard !isOpen(installed) else { return .failed(String(localized: "\(name) is open. Quit it, then update it.")) }
        guard let upgrade = await commands.run(tool, ["upgrade", "--cask", cask.token]), upgrade.status == 0 else {
            return .failed(String(localized: "Homebrew couldn't install the update."))
        }
        return .installed(cask.current)
    }
}
