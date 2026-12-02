import Foundation
import FoundationModels

/// Writes a finding up in plain words with Apple's on-device model. The model only explains:
/// Sammy's fixed rules decide what's flagged, and nothing leaves this Mac.
nonisolated protocol Explaining: Sendable {
    func explain(_ prompt: String) async throws -> String
}

nonisolated enum FindingExplainer {
    nonisolated enum Availability: Equatable, Sendable {
        case available
        /// Apple Intelligence is off in System Settings.
        case notEnabled
        /// This Mac can't run Apple Intelligence.
        case notEligible
        /// The model is still downloading or getting ready.
        case notReady
    }

    static var availability: Availability {
        switch SystemLanguageModel.default.availability {
        case .available: .available
        case .unavailable(.appleIntelligenceNotEnabled): .notEnabled
        case .unavailable(.deviceNotEligible): .notEligible
        case .unavailable: .notReady
        }
    }

    /// What the model is told before every finding.
    static let instructions = """
    You explain one finding from a Mac security check to someone who isn't technical. \
    Write two or three short sentences: what the item is, why the check flagged it, and what they could check next. \
    Use only the facts given. Don't guess names, companies, or versions that aren't in them. \
    Don't say whether it's malware: the check's rules already decided it's worth a look, and that's all that's known. \
    Plain words, no lists, no headings.
    """

    /// The facts about a finding, and nothing else, with the home folder shown as "~".
    static func prompt(for finding: SuspiciousFinding) -> String {
        var lines = [
            "Item: \(finding.name)",
            "Kind: \(kind(of: finding.source))",
        ]
        if let detail = finding.detail { lines.append("Detail: \(tilde(detail))") }
        if let url = finding.url { lines.append("Location: \(tilde(url.path))") }
        lines.append("Signed by: \(finding.developer ?? "no one")")
        lines.append("Why it was flagged:")
        lines += finding.rules.map { "- \($0.title): \($0.detail)" }
        return lines.joined(separator: "\n")
    }

    /// The same for a file that matched XProtect's malware rules.
    static func prompt(for finding: MalwareFinding) -> String {
        var lines = [
            "Item: \(finding.url.lastPathComponent)",
            "Kind: a file that matched the malware rules Apple's XProtect uses",
            "Location: \(tilde(finding.url.deletingLastPathComponent().path))",
        ]
        if let inside = finding.inside {
            lines.append("Inside the archive or disk image: \(inside)")
        }
        lines += [
            "Matched rules (named after the malware Apple wrote them for):",
        ]
        lines += finding.matches.map { "- \($0.title)" }
        return lines.joined(separator: "\n")
    }

    private static func kind(of source: SuspiciousFinding.Source) -> String {
        switch source {
        case .startupItem: "a program that starts on its own when the Mac starts or someone logs in"
        case .scheduled: "a scheduled job, login hook, or line in a shell startup file"
        case .app: "an app"
        case .systemAddOn: "a sign-in plug-in, system extension, or kernel extension"
        case .browserExtension: "a browser extension"
        case .browserSetting: "a browser policy or search setting"
        case .profile: "a configuration profile"
        case .setting: "a system setting"
        }
    }

    private static func tilde(_ text: String) -> String {
        text.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

/// Apple's on-device model, with a fresh session for each finding so one never colors the next.
nonisolated struct OnDeviceExplainer: Explaining {
    @concurrent func explain(_ prompt: String) async throws -> String {
        let session = LanguageModelSession(instructions: FindingExplainer.instructions)
        return try await session.respond(to: prompt).content
    }
}
