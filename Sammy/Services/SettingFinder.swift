import Foundation
import FoundationModels
import NaturalLanguage

/// Ask Sammy: finds the settings behind a request like "make the Dock faster". Sammy lists the
/// changes this Mac could make, and Apple's on-device model may only pick from that list, so it
/// can't make up a setting or a value. Nothing changes until the review sheet is confirmed.
nonisolated protocol ChangePicking: Sendable {
    /// The options that do what's asked, by position.
    func pick(for request: String, from options: [String]) async throws -> [Int]
}

nonisolated enum SettingFinder {
    /// As many settings and options as fit the model's memory with room to answer.
    static let mostSettings = 14
    static let mostOptions = 48

    /// The settings closest to a request: the ones that share its words first, then by meaning.
    static func closest(to request: String, in settings: [Setting]) -> [Setting] {
        let words = Set(stems(request))
        guard !words.isEmpty else { return [] }
        let embedding = NLEmbedding.sentenceEmbedding(for: .english)
        let scored = settings.map { setting in
            let title = setting.title + " " + setting.category.title + " " + setting.tags.map(\.title).joined(separator: " ")
            var score = 2 * Double(words.intersection(stems(title)).count) + Double(words.intersection(stems(setting.note)).count)
            // The distance runs from 0, the same meaning, to 2.
            if let embedding { score += 2 - embedding.distance(between: request.lowercased(), and: setting.title.lowercased()) }
            return (setting, score)
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(mostSettings).map(\.0)
    }

    /// The values a setting could have. Free text is left out. The one it has now stays in, so
    /// asking for what's already so isn't answered with its opposite.
    static func values(for setting: Setting) -> [Value] {
        let all: [Value]
        switch setting.control {
        case .toggle(let on, let off): all = [on, off]
        case .choice(let choices, _): all = choices.map(\.value)
        case .number(let range, let step, _):
            let middle = range.lowerBound + ((range.upperBound - range.lowerBound) / 2 / step).rounded() * step
            var numbers: [Value] = []
            for value in [setting.suggested, .double(range.lowerBound), .double(middle), .double(range.upperBound)].compactMap(\.self)
            where !numbers.contains(where: { $0.matches(value) }) {
                numbers.append(value.shaped(like: setting))
            }
            all = numbers
        case .text, .action: all = []
        }
        return all
    }

    /// An option as the model reads it. Numbers say which way they go, which it can't tell alone.
    static func text(_ value: Value, for setting: Setting, now: Value?) -> String {
        let text = "\(setting.title): \(ValueLabel.text(value, for: setting))"
        if now?.matches(value) == true { return text + " (already so)" }
        guard case .number(_, _, let unit) = setting.control, let old = now?.number, let new = value.number else { return text }
        return switch unit {
        case .seconds: text + (new < old ? " (faster)" : " (slower)")
        case .points: text + (new < old ? " (smaller)" : " (bigger)")
        }
    }

    /// The model's way out when nothing fits. Without it, it picks something anyway.
    static let noneOfThese = "None of these"

    static let instructions = """
    You match a Mac user's request to settings. You get the request and a list of possible changes, each written as "Setting: new value". \
    Pick each change that directly does what was asked, with the value that does it, and leave out anything only loosely related. \
    If the request isn't about a Mac's settings, or nothing on the list does it, pick only "\(noneOfThese)".
    """

    /// The request's words without endings or filler, so "faster animations" finds "animation".
    private static func stems(_ text: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = text.lowercased()
        var found: [String] = []
        tagger.enumerateTags(in: text.lowercased().startIndex..<text.lowercased().endIndex, unit: .word, scheme: .lemma, options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            let word = tag?.rawValue ?? String(text.lowercased()[range])
            if word.count > 2, !filler.contains(word) { found.append(word) }
            return true
        }
        return found
    }

    private static let filler: Set<String> = ["the", "and", "for", "make", "want", "with", "that", "this", "when", "from", "you", "your", "can", "please", "mac", "how", "turn", "get", "not", "are", "all", "its", "have", "setting"]
}

/// Apple's on-device model, held to the list by guided generation.
nonisolated struct OnDevicePicker: ChangePicking {
    @concurrent func pick(for request: String, from options: [String]) async throws -> [Int] {
        let change = DynamicGenerationSchema(name: "Change", anyOf: options + [SettingFinder.noneOfThese])
        let answer = DynamicGenerationSchema(name: "Answer", properties: [
            .init(name: "changes", schema: DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(referenceTo: "Change"), minimumElements: 1, maximumElements: 6)),
        ])
        let schema = try GenerationSchema(root: answer, dependencies: [change])
        let session = LanguageModelSession(instructions: SettingFinder.instructions)
        let prompt = "Request: \(request)\n\nPossible changes:\n" + (options + [SettingFinder.noneOfThese]).map { "- \($0)" }.joined(separator: "\n")
        let response = try await session.respond(to: prompt, schema: schema, options: GenerationOptions(temperature: 0))
        let picked = try response.content.value([String].self, forProperty: "changes")
        guard !picked.contains(SettingFinder.noneOfThese) else { return [] }
        return picked.compactMap { options.firstIndex(of: $0) }
    }
}

/// Stands in for the model in dry runs: picks the first option.
nonisolated struct DryRunPicker: ChangePicking {
    func pick(for request: String, from options: [String]) async throws -> [Int] {
        try await Task.sleep(for: .milliseconds(400))
        return options.isEmpty ? [] : [0]
    }
}
