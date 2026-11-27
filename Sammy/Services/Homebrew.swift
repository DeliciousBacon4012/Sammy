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
