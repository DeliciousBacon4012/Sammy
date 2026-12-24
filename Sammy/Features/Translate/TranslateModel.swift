import Foundation
import Observation
import Translation
import UniformTypeIdentifiers
import os

/// One subtitle or text file in Translate.
struct TranslateJob: Identifiable, Equatable {
    enum State: Equatable {
        case waiting
        case working
        /// The file written, and how many subtitles or lines were translated.
        case done(URL, Int)
        case failed(String)
    }

    var id = UUID()
    let source: URL
    var state: State = .waiting

    var isFinished: Bool {
        switch state {
        case .done, .failed: true
        case .waiting, .working: false
        }
    }
}

/// Files › Translate: subtitles (.srt) and text files dropped here get a translated copy beside
/// them, like "Talk.fr.srt", translated on this Mac by Apple's Translation. macOS asks before
/// downloading a language it doesn't have yet.
@Observable
final class TranslateModel {
    private(set) var jobs: [TranslateJob] = []
    /// The language the files are in, or empty to let Translation tell.
    var source: String {
        didSet { defaults.set(source, forKey: Self.sourceKey) }
    }
    var target: String {
        didSet { defaults.set(target, forKey: Self.targetKey) }
    }
    private(set) var languages: [String] = []
    /// Set when there's work, so the view asks macOS for a translation session.
    private(set) var configuration: TranslationSession.Configuration?
    private(set) var isWorking = false

    static let sourceKey = "translate.source"
    static let targetKey = "translate.target"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fake: (any Translating)?
    @ObservationIgnored private let fixedLanguages: [String]?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var stopping = false

    /// `fake` translates without macOS, for tests and dry runs, and `languages` stands in for the
    /// ones Translation knows.
    init(defaults: UserDefaults = .standard, fake: (any Translating)? = nil, languages: [String]? = nil) {
        self.defaults = defaults
        self.fake = fake
        fixedLanguages = languages
        source = defaults.string(forKey: Self.sourceKey) ?? ""
        target = defaults.string(forKey: Self.targetKey) ?? ""
    }

    var doneCount: Int { jobs.filter { if case .done = $0.state { true } else { false } }.count }
    var failedCount: Int { jobs.filter { if case .failed = $0.state { true } else { false } }.count }

    func loadLanguages() {
        guard languages.isEmpty, loading == nil else { return }
        loading = Task {
            let found = if let fixedLanguages { fixedLanguages } else { await TranslationLanguages.supported() }
            languages = Array(Set(found)).sorted { TranslationLanguages.name(of: $0).localizedStandardCompare(TranslationLanguages.name(of: $1)) == .orderedAscending }
            if !languages.contains(target) {
                // Into the Mac's own language, which is what people usually want to read.
                let own = Locale.current.language
                target = languages.first { $0 == own.minimalIdentifier }
                    ?? languages.first { Locale.Language(identifier: $0).languageCode == own.languageCode }
                    ?? languages.first ?? ""
            }
            translate()
        }
    }

    /// Adds the subtitle and text files among `urls`. Returns how many.
    @discardableResult
    func add(_ urls: [URL]) -> Int {
        let new = urls.filter { url in Self.canTranslate(url) && !jobs.contains { $0.source == url && !$0.isFinished } }
            .map { TranslateJob(source: $0) }
        jobs += new
        loadLanguages()
        translate()
        return new.count
    }

    /// Subtitles, text files, and still pictures.
    nonisolated static func canTranslate(_ url: URL) -> Bool {
        if ["srt", "txt"].contains(url.pathExtension.lowercased()) { return true }
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) && !type.conforms(to: .gif)
    }

    /// Starts on the waiting files: at once with a made-up translator, or by asking the view for
    /// a session for the chosen languages.
    func translate() {
        guard !target.isEmpty, !isWorking, running == nil, jobs.contains(where: { $0.state == .waiting }) else { return }
        if let fake {
            running = Task {
                await run(using: fake)
                running = nil
                translate()
            }
            return
        }
        let wanted = TranslationSession.Configuration(source: source.isEmpty ? nil : Locale.Language(identifier: source), target: Locale.Language(identifier: target))
        if configuration?.source == wanted.source, configuration?.target == wanted.target {
            configuration?.invalidate()
        } else {
            configuration = wanted
        }
    }

    /// Translates every waiting file with `translator`, one at a time.
    func run(using translator: any Translating) async {
        guard !isWorking else { return }
        isWorking = true
        let target = target
        stopping = false
        while !stopping, let index = jobs.firstIndex(where: { $0.state == .waiting }) {
            jobs[index].state = .working
            let job = jobs[index]
            let state = await Self.translate(job.source, to: target, with: translator)
            if let current = jobs.firstIndex(where: { $0.id == job.id }) { jobs[current].state = state }
        }
        isWorking = false
        // Files added while the last one finished after Stop.
        if stopping, configuration != nil { translate() }
    }

    /// Files not started yet are dropped from the list; the one being translated finishes.
    func stop() {
        stopping = true
        jobs.removeAll { $0.state == .waiting }
    }

    func remove(_ job: TranslateJob) {
        guard job.isFinished else { return }
        jobs.removeAll { $0.id == job.id }
    }

    func clearFinished() {
        jobs.removeAll(where: \.isFinished)
    }

    /// For tests.
    func waitUntilDone() async {
        await loading?.value
        await running?.value
    }

    private static func translate(_ source: URL, to target: String, with translator: any Translating) async -> TranslateJob.State {
        do {
            if !["srt", "txt"].contains(source.pathExtension.lowercased()) {
                return try await translatePicture(source, to: target, with: translator)
            }
            let text = try await read(source)
            let isSubtitles = source.pathExtension.lowercased() == "srt"
            let output: String
            let count: Int
            if isSubtitles {
                var cues = SubRip.parse(text)
                guard !cues.isEmpty else { return .failed(String(localized: "Sammy couldn't find any subtitles in this file.")) }
                let translated = try await translator.translate(cues.map { $0.lines.joined(separator: " ") })
                for index in cues.indices { cues[index].lines = Subtitles.wrap(translated[index]) }
                (output, count) = (SubRip.write(cues), cues.count)
            } else {
                // A paragraph at a time, with lines wrapped only to fit joined, so each sentence
                // is translated whole. Translation answers a line break with a blank line, so
                // those go back to single breaks.
                let paragraphs = text.components(separatedBy: "\n\n").map(unwrap)
                let translated = try await translator.translate(paragraphs).map { $0.replacingOccurrences(of: "\n\n", with: "\n") }
                let lines = text.components(separatedBy: .newlines)
                let joined = translated.joined(separator: "\n\n")
                (output, count) = (text.hasSuffix("\n") && !joined.hasSuffix("\n") ? joined + "\n" : joined, lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count)
            }
            let destination = destination(for: source, language: target)
            try await write(output, to: destination)
            return .done(destination, count)
        } catch let error as TranslationError {
            Log.files.error("Couldn't translate a file: \(error.logCode, privacy: .public)")
            return .failed(error.failureReason ?? error.errorDescription ?? String(localized: "Sammy couldn't translate this file."))
        } catch {
            Log.files.error("Couldn't translate a file: \(error.logCode, privacy: .public)")
            return .failed(String(localized: "Sammy couldn't translate this file: \(OutputFolder.reason(error))"))
        }
    }

    /// A copy of the picture with each line of text covered and written again in the target
    /// language.
    private static func translatePicture(_ source: URL, to target: String, with translator: any Translating) async throws -> TranslateJob.State {
        let reading: PictureText.Reading
        do {
            reading = try await readPicture(source)
        } catch {
            return .failed(String(localized: "Sammy couldn't read this picture."))
        }
        guard !reading.lines.isEmpty else { return .failed(String(localized: "Sammy didn't find any text in this picture.")) }
        let translated = try await translator.translate(reading.lines.map(\.text))
        let destination = destination(for: source, language: target, extension: reading.type.preferredFilenameExtension)
        try await drawPicture(reading, translated, to: destination)
        return .done(destination, reading.lines.count)
    }

    @concurrent private static func readPicture(_ url: URL) async throws -> PictureText.Reading {
        try PictureText.read(url)
    }

    @concurrent private static func drawPicture(_ reading: PictureText.Reading, _ texts: [String], to url: URL) async throws {
        try PictureText.write(PictureText.draw(texts, over: reading.lines, in: reading.image), as: reading.type, to: url)
    }

    @concurrent private static func read(_ url: URL) async throws -> String {
        decode(try Data(contentsOf: url))
    }

    /// Joins lines broken only to fit a width. A line that ends a sentence, or is empty, keeps
    /// its break, so lists and short lines stay as they are.
    nonisolated static func unwrap(_ paragraph: String) -> String {
        let lines = paragraph.components(separatedBy: "\n")
        var result = ""
        for (index, line) in lines.enumerated() {
            result += line
            guard index < lines.count - 1 else { break }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let endsSentence = trimmed.last.map { ".!?:;…。！？\"”)".contains($0) } ?? true
            result += endsSentence || lines[index + 1].trimmingCharacters(in: .whitespaces).isEmpty ? "\n" : " "
        }
        return result
    }

    /// Text in UTF-8, or UTF-16 as Windows tools often save subtitles, or Latin-1 at worst.
    /// Line endings become "\n", so Windows files split into lines and paragraphs too.
    nonisolated static func decode(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(3))
        let text: String = if bytes.starts(with: [0xFE, 0xFF]) || bytes.starts(with: [0xFF, 0xFE]) {
            String(data: data, encoding: .utf16) ?? ""
        } else if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            String(decoding: data.dropFirst(3), as: UTF8.self)
        } else {
            String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    @concurrent private static func write(_ text: String, to url: URL) async throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// "Talk.fr.srt" beside "Talk.srt", or "Talk 2.fr.srt" if that's taken.
    nonisolated static func destination(for source: URL, language: String, extension: String? = nil) -> URL {
        let folder = OutputFolder.folder(for: source)
        let name = source.deletingPathExtension().lastPathComponent
        let ext = `extension` ?? source.pathExtension.lowercased()
        var number = 1
        while true {
            let url = folder.appendingPathComponent(number == 1 ? name : "\(name) \(number)")
                .appendingPathExtension(language).appendingPathExtension(ext)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }
}
