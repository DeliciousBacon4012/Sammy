import Foundation
import Observation
import OSLog
import UniformTypeIdentifiers

/// One photo in Cut Out Subject.
struct CutOutJob: Identifiable, Equatable {
    enum State: Equatable {
        case waiting
        case working
        /// The transparent PNG.
        case done(URL)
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

/// Files › Cut Out Subject: photos dropped here get "Name (Cut Out).png" beside them, with only
/// the subject on a transparent background. One at a time.
@Observable
final class CutOutModel {
    private(set) var jobs: [CutOutJob] = []
    private var running: Task<Void, Never>?

    var isWorking: Bool { running != nil }
    var doneCount: Int { jobs.filter { if case .done = $0.state { true } else { false } }.count }
    var failedCount: Int { jobs.filter { if case .failed = $0.state { true } else { false } }.count }

    /// Still pictures, not GIFs or PDFs.
    @discardableResult
    func add(_ urls: [URL]) -> Int {
        let new = urls.filter { url in
            guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image), !type.conforms(to: .gif) else { return false }
            return !jobs.contains { $0.source == url && !$0.isFinished }
        }
        .map { CutOutJob(source: $0) }
        jobs += new
        startIfNeeded()
        return new.count
    }

    func remove(_ job: CutOutJob) {
        guard job.isFinished else { return }
        jobs.removeAll { $0.id == job.id }
    }

    func clearFinished() {
        jobs.removeAll(where: \.isFinished)
    }

    func waitUntilDone() async {
        await running?.value
    }

    private func startIfNeeded() {
        guard running == nil else { return }
        running = Task {
            while let index = jobs.firstIndex(where: { $0.state == .waiting }) {
                jobs[index].state = .working
                let job = jobs[index]
                let state = await Self.cutOut(job.source)
                if let current = jobs.firstIndex(where: { $0.id == job.id }) { jobs[current].state = state }
            }
            running = nil
        }
    }

    @concurrent private static func cutOut(_ source: URL) async -> CutOutJob.State {
        let destination = destination(for: source)
        do {
            try SubjectCutter.cutOut(source, to: destination)
            return .done(destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            Log.files.error("Cut Out failed: \(error.logCode, privacy: .public)")
            return switch error {
            case SubjectCutter.Failure.noSubject: .failed(String(localized: "Sammy didn't find a subject to cut out."))
            case SubjectCutter.Failure.unreadable: .failed(String(localized: "Sammy couldn't read this picture."))
            case SubjectCutter.Failure.unwritable: .failed(String(localized: "Sammy couldn't save the cutout in \(destination.deletingLastPathComponent().lastPathComponent)."))
            default: .failed(String(localized: "Vision couldn't look at this picture: \(OutputFolder.reason(error))"))
            }
        }
    }

    /// "Name (Cut Out).png" beside the original, or "Name (Cut Out 2).png".
    nonisolated static func destination(for source: URL) -> URL {
        let png = source.deletingPathExtension().appendingPathExtension("png")
        return ScrubModel.destination(for: png, suffix: String(localized: "Cut Out"))
    }
}
