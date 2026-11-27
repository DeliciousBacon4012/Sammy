import Foundation
import Observation

/// Files › Verify Download: one file's fingerprints, a pasted one to compare, and who signed
/// it. Everything is read on this Mac; VirusTotal is asked only from its own button.
@Observable
final class VerifyModel {
    private(set) var file: URL?
    private(set) var size: Int64?
    private(set) var hashes: [FileHasher.Algorithm: String]?
    private(set) var signature: DownloadSignature?
    private(set) var isReading = false
    /// The file couldn't be read to make its fingerprints.
    private(set) var unreadable = false
    /// An app or other folder: it has a signature but no single fingerprint.
    private(set) var isFolder = false
    /// What was pasted from the download page.
    var pasted = ""

    @ObservationIgnored private let commands: any CommandRunning
    @ObservationIgnored private var task: Task<Void, Never>?

    init(commands: any CommandRunning = ProcessRunner()) {
        self.commands = commands
    }

    var comparison: DownloadVerifier.Comparison {
        hashes.map { DownloadVerifier.compare(pasted, with: $0) } ?? .empty
    }

    /// Reads a file's fingerprints and signature, keeping what was pasted.
    func open(_ url: URL) {
        task?.cancel()
        file = url
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        size = values?.fileSize.map(Int64.init)
        isFolder = values?.isDirectory ?? false
        hashes = nil
        signature = nil
        unreadable = false
        isReading = true
        task = Task { await read(url) }
    }

    func clear() {
        task?.cancel()
        file = nil
        size = nil
        isFolder = false
        unreadable = false
        hashes = nil
        signature = nil
        pasted = ""
        isReading = false
    }

    /// Waits for the reading that's going on, for tests and debug commands.
    func waitUntilRead() async {
        await task?.value
    }

    private func read(_ url: URL) async {
        let folder = isFolder
        async let hashes = folder ? nil : Self.hashes(url)
        async let signature = Self.signature(url, commands: commands)
        let (read, signed) = await (hashes, signature)
        guard !Task.isCancelled, file == url else { return }
        self.hashes = read
        unreadable = read == nil && !folder
        self.signature = signed
        isReading = false
    }

    @concurrent private static func hashes(_ url: URL) async -> [FileHasher.Algorithm: String]? {
        FileHasher.hashes(url)
    }

    /// Off the main thread: notarization may ask Apple about a program without a ticket.
    @concurrent private static func signature(_ url: URL, commands: any CommandRunning) async -> DownloadSignature {
        await DownloadVerifier.signature(of: url, commands: commands)
    }
}
