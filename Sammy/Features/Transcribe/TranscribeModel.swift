import Foundation
import Observation
import UniformTypeIdentifiers
import os

/// One recording or video in Transcribe.
struct TranscribeJob: Identifiable, Equatable {
    enum State: Equatable {
        case waiting
        /// How far through the file, from 0 to 1.
        case working(Double)
        /// The file written, and how many subtitles or lines it has.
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

/// Files › Transcribe: recordings and videos dropped here get subtitles (.srt) or a text file
/// beside them, heard on this Mac by Apple's speech model. A language's model is downloaded
/// from Apple once, only when asked; files wait until it's there.
@Observable
final class TranscribeModel {
    private(set) var jobs: [TranscribeJob] = []
    var format: TranscriptFormat {
        didSet { defaults.set(format.rawValue, forKey: Self.formatKey) }
    }
    /// The chosen language, as a BCP 47 identifier like "en-US".
    var language: String {
        didSet {
            defaults.set(language, forKey: Self.languageKey)
            installError = nil
            startIfNeeded()
        }
    }
    /// Languages this Mac can transcribe, by name.
    private(set) var supported: [String] = []
    private(set) var installed: Set<String> = []
    private(set) var hasLoadedLanguages = false
    private(set) var isInstalling = false
    private(set) var installError: String?

    static let formatKey = "transcribe.format"
    static let languageKey = "transcribe.language"

    @ObservationIgnored private let transcriber: any Transcribing
    @ObservationIgnored private let models: any SpeechModels
    @ObservationIgnored private let defaults: UserDefaults
    private var running: Task<Void, Never>?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var installing: Task<Void, Never>?

    init(transcriber: any Transcribing = LiveTranscriber(), models: any SpeechModels = LiveSpeechModels(), defaults: UserDefaults = .standard) {
        self.transcriber = transcriber
        self.models = models
        self.defaults = defaults
        format = defaults.string(forKey: Self.formatKey).flatMap(TranscriptFormat.init(rawValue:)) ?? .subtitles
        language = defaults.string(forKey: Self.languageKey) ?? ""
    }

    var isLanguageInstalled: Bool { installed.contains(language) }
    var isWorking: Bool { running != nil }
    var doneCount: Int { jobs.filter { if case .done = $0.state { true } else { false } }.count }
    var failedCount: Int { jobs.filter { if case .failed = $0.state { true } else { false } }.count }

    static func name(of language: String) -> String {
        Locale.current.localizedString(forIdentifier: language) ?? language
    }

    /// Reads which languages this Mac supports and has. Nothing is downloaded.
    func loadLanguages() {
        guard loading == nil else { return }
        loading = Task {
            let (supported, installed) = await models.languages()
            let identifiers = supported.map { $0.identifier(.bcp47) }
            self.supported = identifiers.sorted { Self.name(of: $0).localizedStandardCompare(Self.name(of: $1)) == .orderedAscending }
            self.installed = Set(installed.map { $0.identifier(.bcp47) })
            if !identifiers.contains(language), let match = Self.closest(to: .current, in: identifiers) {
                language = match
            }
            hasLoadedLanguages = true
            startIfNeeded()
        }
    }

    /// The Mac's own language and region, or its language anywhere, or nothing.
    nonisolated static func closest(to locale: Locale, in identifiers: [String]) -> String? {
        let code = locale.language.languageCode?.identifier
        let region = locale.region?.identifier
        let locales = identifiers.map { ($0, Locale(identifier: $0)) }
        return locales.first { $0.1.language.languageCode?.identifier == code && $0.1.region?.identifier == region }?.0
            ?? locales.first { $0.1.language.languageCode?.identifier == code }?.0
    }

    /// Downloads the chosen language's speech model from Apple.
    func installLanguage() {
        guard !isInstalling, !language.isEmpty, !isLanguageInstalled else { return }
        isInstalling = true
        installError = nil
        let language = language
        installing = Task {
            do {
                try await models.install(Locale(identifier: language))
                installed = Set(await models.languages().installed.map { $0.identifier(.bcp47) })
                if !installed.contains(language) { installError = String(localized: "macOS didn't finish downloading it. Try again later.") }
            } catch {
                Log.files.error("Couldn't download the speech model for \(language, privacy: .public): \(error.logCode, privacy: .public)")
                installError = String(localized: "Sammy couldn't download it: \(OutputFolder.reason(error))")
            }
            isInstalling = false
            installing = nil
            startIfNeeded()
        }
    }

    /// Adds the recordings and videos among `urls`. Returns how many.
    @discardableResult
    func add(_ urls: [URL]) -> Int {
        let new = urls.filter { url in
            guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .audio) || type.conforms(to: .movie) else { return false }
            return !jobs.contains { $0.source == url && !$0.isFinished }
        }
        .map { TranscribeJob(source: $0) }
        jobs += new
        if !hasLoadedLanguages { loadLanguages() }
        startIfNeeded()
        return new.count
    }

    func remove(_ job: TranscribeJob) {
        guard job.isFinished else { return }
        jobs.removeAll { $0.id == job.id }
    }

    func clearFinished() {
        jobs.removeAll(where: \.isFinished)
    }

    /// Waits for languages, a download, and every file that can run, for tests.
    func waitUntilDone() async {
        await loading?.value
        await installing?.value
        await running?.value
    }

    private func startIfNeeded() {
        guard running == nil, isLanguageInstalled, jobs.contains(where: { $0.state == .waiting }) else { return }
        running = Task {
            while !Task.isCancelled, isLanguageInstalled, let index = jobs.firstIndex(where: { $0.state == .waiting }) {
                jobs[index].state = .working(0)
                let job = jobs[index]
                let state = await Self.run(job.source, locale: Locale(identifier: language), format: format, transcriber: transcriber) { fraction in
                    Task { @MainActor in self.update(job.id, fraction) }
                }
                if let current = jobs.firstIndex(where: { $0.id == job.id }) { jobs[current].state = state }
            }
            running = nil
            // Files added while the last one was stopping.
            startIfNeeded()
        }
    }

    /// Stops the file being heard and drops the ones not started.
    func stop() {
        jobs.removeAll { $0.state == .waiting }
        running?.cancel()
    }

    private func update(_ id: UUID, _ fraction: Double) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), case .working = jobs[index].state else { return }
        jobs[index].state = .working(fraction)
    }

    @concurrent private static func run(_ source: URL, locale: Locale, format: TranscriptFormat, transcriber: any Transcribing, progress: @escaping @Sendable (Double) -> Void) async -> TranscribeJob.State {
        do {
            let transcript = try await transcriber.transcribe(source, locale: locale, progress: progress)
            guard !transcript.phrases.isEmpty else { return .failed(String(localized: "Sammy didn't hear anyone speaking.")) }
            let text: String
            let count: Int
            switch format {
            case .subtitles:
                let cues = Subtitles.cues(transcript)
                (text, count) = (Subtitles.srt(cues), cues.count)
            case .text:
                (text, count) = (transcript.plainText, transcript.phrases.count)
            }
            let destination = destination(for: source, format: format)
            try text.write(to: destination, atomically: true, encoding: .utf8)
            return .done(destination, count)
        } catch LiveTranscriber.Failure.noAudio {
            return .failed(String(localized: "This file has no sound."))
        } catch is CancellationError {
            return .failed(String(localized: "Stopped."))
        } catch {
            Log.files.error("Couldn't transcribe a file: \(error.logCode, privacy: .public)")
            return .failed(String(localized: "Sammy couldn't transcribe this file: \(OutputFolder.reason(error))"))
        }
    }

    /// "Name.srt" beside the original, which players open with the video, or "Name 2.srt".
    nonisolated static func destination(for source: URL, format: TranscriptFormat) -> URL {
        let folder = OutputFolder.folder(for: source)
        let name = source.deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            let url = folder.appendingPathComponent(number == 1 ? name : "\(name) \(number)").appendingPathExtension(format.rawValue)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }
}
