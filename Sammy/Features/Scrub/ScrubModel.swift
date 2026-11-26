import Foundation
import Observation

/// One file in Remove Details.
struct ScrubJob: Identifiable, Equatable {
    enum State: Equatable {
        case waiting
        case working
        /// Where the clean copy is.
        case done(URL)
        /// Why it couldn't be cleaned.
        case failed(String)
    }

    var id = UUID()
    let source: URL
    let kind: CompressJob.Kind
    var state: State = .waiting

    var isFinished: Bool {
        switch state {
        case .done, .failed: true
        case .waiting, .working: false
        }
    }
}

/// Files › Remove Details: pictures, videos, and PDFs dropped here get a copy without the
/// details that say where, on what, and by whom they were made, saved beside the original as
/// "Name (Clean)". With Replace Originals, the original goes to the Trash and the copy takes
/// its name. Files start as soon as they arrive, one at a time.
@Observable
final class ScrubModel {
    private(set) var jobs: [ScrubJob] = []
    var replacesOriginals: Bool {
        didSet { UserDefaults.standard.set(replacesOriginals, forKey: Self.replacesKey) }
    }

    static let replacesKey = "scrub.replacesOriginals"

    @ObservationIgnored private let trash: any Trashing
    @ObservationIgnored private var running: Task<Void, Never>?

    init(trash: any Trashing = LiveTrash()) {
        self.trash = trash
        replacesOriginals = UserDefaults.standard.bool(forKey: Self.replacesKey)
    }

    var isWorking: Bool { running != nil }
    var doneCount: Int { jobs.filter { if case .done = $0.state { true } else { false } }.count }
    var failedCount: Int { jobs.filter { if case .failed = $0.state { true } else { false } }.count }

    /// Adds the pictures, videos, and PDFs among `urls` and starts them. Returns how many.
    @discardableResult
    func add(_ urls: [URL]) -> Int {
        let new = urls.compactMap { url -> ScrubJob? in
            guard let kind = CompressModel.kind(of: url), !jobs.contains(where: { $0.source == url && !$0.isFinished }) else { return nil }
            return ScrubJob(source: url, kind: kind)
        }
        jobs += new
        startIfNeeded()
        return new.count
    }

    func remove(_ job: ScrubJob) {
        guard job.isFinished else { return }
        jobs.removeAll { $0.id == job.id }
    }

    func clearFinished() {
        jobs.removeAll(where: \.isFinished)
    }

    /// Waits for every file to finish, for tests.
    func waitUntilDone() async {
        await running?.value
    }

    private func startIfNeeded() {
        guard running == nil else { return }
        running = Task {
            while let index = jobs.firstIndex(where: { $0.state == .waiting }) {
                jobs[index].state = .working
                let job = jobs[index]
                let state = await clean(job)
                if let current = jobs.firstIndex(where: { $0.id == job.id }) { jobs[current].state = state }
            }
            running = nil
        }
    }

    private func clean(_ job: ScrubJob) async -> ScrubJob.State {
        let destination = Self.destination(for: job.source)
        do {
            switch job.kind {
            case .image, .gif: try await MetadataScrubber.scrubImage(job.source, to: destination)
            case .video: try await MetadataScrubber.scrubVideo(job.source, to: destination)
            case .pdf: try await MetadataScrubber.scrubPDF(job.source, to: destination)
            }
        } catch {
            // The name was free, so anything there is a partly written copy.
            try? FileManager.default.removeItem(at: destination)
            return .failed(Self.reason(error))
        }
        return .done(replacesOriginals ? await CompressModel.replace(job.source, with: destination, trash: trash) : destination)
    }

    /// "Name (Clean).jpg" beside the original, or "Name (Clean 2).jpg" and so on.
    static func destination(for source: URL) -> URL {
        let folder = source.deletingLastPathComponent()
        let name = source.deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            let suffix = number == 1 ? String(localized: "Clean") : String(localized: "Clean \(number)")
            let url = folder.appendingPathComponent("\(name) (\(suffix))").appendingPathExtension(source.pathExtension)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }

    static func reason(_ error: any Error) -> String {
        switch error {
        case MetadataScrubber.Failure.locked: String(localized: "This PDF has a password, and saving it again would remove it.")
        case MetadataScrubber.Failure.unreadable: String(localized: "Sammy couldn't read this file.")
        default: String(localized: "Sammy couldn't save the clean copy.")
        }
    }
}
