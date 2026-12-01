import Foundation
import Observation
import OSLog

/// One PDF in Make Searchable.
struct SearchableJob: Identifiable, Equatable {
    enum State: Equatable {
        case waiting
        case working
        /// The searchable copy, and how many pages were read.
        case done(URL, Int)
        /// Nothing to do: every page already has text.
        case alreadySearchable
        case failed(String)
    }

    var id = UUID()
    let source: URL
    var state: State = .waiting

    var isFinished: Bool {
        switch state {
        case .done, .alreadySearchable, .failed: true
        case .waiting, .working: false
        }
    }
}

/// Files › Make Searchable: scanned PDFs dropped here get a copy, "Name (Searchable).pdf", whose
/// text can be searched, selected, and copied. One at a time, since reading pages is heavy.
@Observable
final class SearchableModel {
    private(set) var jobs: [SearchableJob] = []
    private var running: Task<Void, Never>?

    var isWorking: Bool { running != nil }
    var doneCount: Int { jobs.filter { if case .done = $0.state { true } else { false } }.count }
    var failedCount: Int { jobs.filter { if case .failed = $0.state { true } else { false } }.count }

    @discardableResult
    func add(_ urls: [URL]) -> Int {
        let new = urls.filter { url in url.pathExtension.lowercased() == "pdf" && !jobs.contains { $0.source == url && !$0.isFinished } }
            .map { SearchableJob(source: $0) }
        jobs += new
        startIfNeeded()
        return new.count
    }

    func remove(_ job: SearchableJob) {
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
                let state = await Self.make(job.source)
                if let current = jobs.firstIndex(where: { $0.id == job.id }) { jobs[current].state = state }
            }
            running = nil
        }
    }

    @concurrent private static func make(_ source: URL) async -> SearchableJob.State {
        let destination = ScrubModel.destination(for: source, suffix: String(localized: "Searchable"))
        do {
            return .done(destination, try SearchablePDF.make(source, to: destination))
        } catch SearchablePDF.Failure.alreadySearchable {
            return .alreadySearchable
        } catch SearchablePDF.Failure.locked {
            return .failed(String(localized: "This PDF needs a password to open, so Sammy can't read it."))
        } catch SearchablePDF.Failure.unreadable {
            return .failed(String(localized: "Sammy couldn't read this PDF."))
        } catch SearchablePDF.Failure.noText {
            return .failed(String(localized: "Sammy found no text on its scanned pages, so no copy was made."))
        } catch SearchablePDF.Failure.unwritable {
            Log.files.error("Make Searchable couldn't write its copy")
            return .failed(String(localized: "Sammy couldn't save the copy in \(destination.deletingLastPathComponent().lastPathComponent)."))
        } catch {
            Log.files.error("Make Searchable failed: \(error.logCode, privacy: .public)")
            return .failed(String(localized: "Vision couldn't read the pages: \(OutputFolder.reason(error))"))
        }
    }
}
