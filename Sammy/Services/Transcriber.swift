import AVFoundation
import CoreMedia
import Foundation
import Speech
import UniformTypeIdentifiers

/// A word or two of speech, and when it's said, in seconds from the start.
nonisolated struct TimedText: Equatable, Sendable {
    var text: String
    var start: Double
    var end: Double
}

/// What was heard in a file: each phrase the transcriber finished, in order, as its words.
nonisolated struct Transcript: Equatable, Sendable {
    var phrases: [[TimedText]]

    /// One phrase per line.
    var plainText: String {
        phrases.map(Self.join).filter { !$0.isEmpty }.joined(separator: "\n") + "\n"
    }

    /// The words run together as they were heard; each carries its own leading space.
    static func join(_ words: [TimedText]) -> String {
        words.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// What Transcribe writes beside each file.
nonisolated enum TranscriptFormat: String, CaseIterable, Sendable {
    /// SubRip subtitles, which video players pick up when the name matches the video's.
    case subtitles = "srt"
    case text = "txt"
}

/// Turns a transcript into SubRip subtitles: cues of at most two lines and a few seconds,
/// broken between words, and never across phrases.
nonisolated enum Subtitles {
    struct Cue: Equatable {
        var start: Double
        var end: Double
        var lines: [String]
    }

    /// Characters per line, the usual limit for subtitles that stay readable.
    static let lineLength = 42
    static let longestCue = 6.0

    /// A long phrase is split into pieces of about equal length, rather than full cues and a
    /// short leftover.
    static func cues(_ transcript: Transcript) -> [Cue] {
        var cues: [Cue] = []
        for phrase in transcript.phrases {
            let length = Double(Transcript.join(phrase).count)
            let duration = (phrase.last?.end ?? 0) - (phrase.first?.start ?? 0)
            var pieces = max(1, Int((length / Double(lineLength * 2)).rounded(.up)), Int((duration / longestCue).rounded(.up)))
            let target = length / Double(pieces)
            var current: [TimedText] = []
            func flush() {
                let text = Transcript.join(current)
                if !text.isEmpty, let first = current.first, let last = current.last {
                    cues.append(Cue(start: first.start, end: max(last.end, first.start + 0.5), lines: wrap(text)))
                }
                current = []
            }
            for word in phrase {
                if let first = current.first {
                    let now = Double(Transcript.join(current).count)
                    let next = Double(Transcript.join(current + [word]).count)
                    let tooLong = next > Double(lineLength * 2) || word.end - first.start > longestCue
                    // Another word would take this piece further from an even share.
                    let even = pieces > 1 && abs(now - target) <= abs(next - target)
                    if tooLong || even {
                        flush()
                        pieces = max(1, pieces - 1)
                    }
                }
                current.append(word)
            }
            flush()
        }
        // A cue never runs into the next one.
        for index in cues.indices.dropLast() where cues[index].end > cues[index + 1].start {
            cues[index].end = cues[index + 1].start
        }
        return cues
    }

    /// One line, or two of about equal length broken at the space nearest the middle.
    static func wrap(_ text: String) -> [String] {
        guard text.count > lineLength else { return [text] }
        let middle = text.index(text.startIndex, offsetBy: text.count / 2)
        let spaces = text.indices.filter { text[$0] == " " }
        guard let split = spaces.min(by: { abs(text.distance(from: $0, to: middle)) < abs(text.distance(from: $1, to: middle)) }) else { return [text] }
        return [String(text[..<split]), String(text[text.index(after: split)...])]
    }

    static func srt(_ cues: [Cue]) -> String {
        cues.enumerated().map { index, cue in
            "\(index + 1)\n\(timestamp(cue.start)) --> \(timestamp(cue.end))\n\(cue.lines.joined(separator: "\n"))\n"
        }
        .joined(separator: "\n")
    }

    /// "01:02:03,456"
    static func timestamp(_ seconds: Double) -> String {
        let milliseconds = Int((max(0, seconds) * 1000).rounded())
        let (hours, rest) = milliseconds.quotientAndRemainder(dividingBy: 3_600_000)
        let (minutes, rest2) = rest.quotientAndRemainder(dividingBy: 60_000)
        let (secs, millis) = rest2.quotientAndRemainder(dividingBy: 1000)
        return String(format: "%02d:%02d:%02d,%03d", hours, minutes, secs, millis)
    }
}

/// Hears the speech in a recording or video. The live one runs Apple's speech model on this
/// Mac; tests and dry runs answer with made-up words.
nonisolated protocol Transcribing: Sendable {
    /// `progress` gets how far through the file it is, from 0 to 1.
    func transcribe(_ url: URL, locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws -> Transcript
}

nonisolated struct LiveTranscriber: Transcribing {
    enum Failure: Error {
        /// The file has no sound to hear.
        case noAudio
    }

    func transcribe(_ url: URL, locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws -> Transcript {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("Sammy Transcribe \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        let file = try await Self.audioFile(for: url, work: work)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collecting = Task {
            var phrases: [[TimedText]] = []
            for try await result in transcriber.results {
                phrases.append(Self.words(in: result.text))
                if duration > 0 { progress(min(1, result.range.end.seconds / duration)) }
            }
            return phrases
        }
        do {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            collecting.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
        return Transcript(phrases: try await collecting.value.filter { !$0.isEmpty })
    }

    /// Each timed run of a result, with untimed text (like punctuation) kept on the word before.
    static func words(in text: AttributedString) -> [TimedText] {
        var words: [TimedText] = []
        for run in text.runs {
            let piece = String(text[run.range].characters)
            if let range = run.audioTimeRange {
                words.append(TimedText(text: piece, start: range.start.seconds, end: range.end.seconds))
            } else if !words.isEmpty {
                words[words.count - 1].text += piece
            } else if !piece.trimmingCharacters(in: .whitespaces).isEmpty {
                words.append(TimedText(text: piece, start: 0, end: 0))
            }
        }
        return words
    }

    /// An audio file opens as it is; a video's sound is copied out to a temporary file first.
    private static func audioFile(for url: URL, work: URL) async throws -> AVAudioFile {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        if type?.conforms(to: .audio) == true, let file = try? AVAudioFile(forReading: url) { return file }
        let asset = AVURLAsset(url: url)
        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw Failure.noAudio }
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw Failure.noAudio }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let audio = work.appendingPathComponent("Sound.m4a")
        try await export.export(to: audio, as: .m4a)
        return try AVAudioFile(forReading: audio)
    }
}

/// The speech models for each language: which this Mac supports, which are already on it, and
/// downloading one. Apple's models are shared by every app and kept by macOS.
nonisolated protocol SpeechModels: Sendable {
    func languages() async -> (supported: [Locale], installed: [Locale])
    func install(_ locale: Locale) async throws
}

nonisolated struct LiveSpeechModels: SpeechModels {
    func languages() async -> (supported: [Locale], installed: [Locale]) {
        guard SpeechTranscriber.isAvailable else { return ([], []) }
        return (await SpeechTranscriber.supportedLocales, await SpeechTranscriber.installedLocales)
    }

    /// Downloads the model from Apple, only when asked.
    func install(_ locale: Locale) async throws {
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
    }
}

/// Stands in for the models in tests and dry runs: nothing is downloaded.
actor FakeSpeechModels: SpeechModels {
    private let supported: [Locale]
    private var installed: [Locale]

    init(supported: [Locale], installed: [Locale]) {
        self.supported = supported
        self.installed = installed
    }

    func languages() async -> (supported: [Locale], installed: [Locale]) { (supported, installed) }

    func install(_ locale: Locale) async throws {
        try await Task.sleep(for: .milliseconds(300))
        installed.append(locale)
    }
}

/// Answers every file with the same few phrases, a little at a time, and fails on files whose
/// name contains "silent", like a video with no sound.
nonisolated struct FakeTranscriber: Transcribing {
    var delay: Duration = .milliseconds(150)

    static let sample = Transcript(phrases: [
        [TimedText(text: "Welcome", start: 0.4, end: 0.9), TimedText(text: " back", start: 0.9, end: 1.2), TimedText(text: " to", start: 1.2, end: 1.3), TimedText(text: " the", start: 1.3, end: 1.4), TimedText(text: " show.", start: 1.4, end: 1.9)],
        [TimedText(text: "Today", start: 2.5, end: 2.9), TimedText(text: " we're", start: 2.9, end: 3.1), TimedText(text: " looking", start: 3.1, end: 3.5), TimedText(text: " at", start: 3.5, end: 3.6), TimedText(text: " how", start: 3.6, end: 3.8), TimedText(text: " to", start: 3.8, end: 3.9), TimedText(text: " keep", start: 3.9, end: 4.2), TimedText(text: " a", start: 4.2, end: 4.3), TimedText(text: " Mac", start: 4.3, end: 4.6), TimedText(text: " private", start: 4.6, end: 5.1), TimedText(text: " without", start: 5.1, end: 5.5), TimedText(text: " giving", start: 5.5, end: 5.8), TimedText(text: " up", start: 5.8, end: 6.0), TimedText(text: " the", start: 6.0, end: 6.1), TimedText(text: " things", start: 6.1, end: 6.4), TimedText(text: " that", start: 6.4, end: 6.5), TimedText(text: " make", start: 6.5, end: 6.7), TimedText(text: " it", start: 6.7, end: 6.8), TimedText(text: " pleasant", start: 6.8, end: 7.3), TimedText(text: " to", start: 7.3, end: 7.4), TimedText(text: " use.", start: 7.4, end: 7.9)],
        [TimedText(text: "Let's", start: 8.6, end: 8.9), TimedText(text: " start.", start: 8.9, end: 9.4)],
    ])

    func transcribe(_ url: URL, locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws -> Transcript {
        if url.lastPathComponent.localizedCaseInsensitiveContains("silent") { throw LiveTranscriber.Failure.noAudio }
        for step in 1...4 {
            try await Task.sleep(for: delay)
            progress(Double(step) / 4)
        }
        return Self.sample
    }
}
