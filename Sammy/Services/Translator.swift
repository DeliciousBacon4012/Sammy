import Foundation
import Translation

/// Reads and writes SubRip subtitles, keeping each cue's timing line exactly as it was.
nonisolated enum SubRip {
    struct Cue: Equatable {
        /// "00:00:01,000 --> 00:00:02,500", and any position details after it.
        var timing: String
        var lines: [String]
    }

    static func parse(_ text: String) -> [Cue] {
        let clean = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{FEFF}", with: "")
        return clean.components(separatedBy: "\n\n").compactMap { block in
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timing = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            return Cue(timing: lines[timing].trimmingCharacters(in: .whitespaces), lines: Array(lines[(timing + 1)...]))
        }
    }

    static func write(_ cues: [Cue]) -> String {
        cues.enumerated().map { index, cue in
            "\(index + 1)\n\(cue.timing)\n\(cue.lines.joined(separator: "\n"))\n"
        }
        .joined(separator: "\n")
    }
}

/// Translates pieces of text in order. The live one is a `TranslationSession` that macOS hands
/// the window; tests and dry runs use a made-up one.
protocol Translating {
    func translate(_ texts: [String]) async throws -> [String]
}

struct LiveTranslator: Translating {
    let session: TranslationSession

    /// Empty pieces are kept as they are; the rest go in one batch, matched back by number.
    func translate(_ texts: [String]) async throws -> [String] {
        let requests = texts.indices.filter { !texts[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { TranslationSession.Request(sourceText: texts[$0], clientIdentifier: String($0)) }
        guard !requests.isEmpty else { return texts }
        var translated = texts
        // The session and requests aren't marked Sendable yet. Sammy uses the session for one
        // batch at a time, from the task macOS handed it to, so nothing touches them meanwhile.
        nonisolated(unsafe) let session = session
        nonisolated(unsafe) let batch = requests
        for response in try await session.translations(from: batch) {
            if let index = response.clientIdentifier.flatMap(Int.init), translated.indices.contains(index) {
                translated[index] = response.targetText
            }
        }
        return translated
    }
}

/// Marks each piece with the target language, so a dry run shows what would change.
struct FakeTranslator: Translating {
    let target: String

    func translate(_ texts: [String]) async throws -> [String] {
        try await Task.sleep(for: .milliseconds(200))
        return texts.map { $0.isEmpty ? $0 : "[\(target)] \($0)" }
    }
}

/// The languages the Translation framework knows, as short identifiers like "fr" or "zh-Hans".
nonisolated enum TranslationLanguages {
    @concurrent static func supported() async -> [String] {
        await LanguageAvailability().supportedLanguages.map(\.minimalIdentifier)
    }

    static func name(of identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }
}
