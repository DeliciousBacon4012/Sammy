import Foundation

/// Downloads an update. The live one uses a fresh session with no cookies; tests and dry runs
/// copy from a folder.
nonisolated protocol UpdateDownloading: Sendable {
    func download(_ url: URL, to folder: URL) async throws -> URL
}

nonisolated struct LiveUpdateDownloader: UpdateDownloading {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration)
    }()

    func download(_ url: URL, to folder: URL) async throws -> URL {
        guard url.scheme == "https" else { throw LiveFeedFetcher.FetchError.notHTTPS }
        let (temporary, response) = try await Self.session.download(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw LiveFeedFetcher.FetchError.status(http.statusCode) }
        let file = folder.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.moveItem(at: temporary, to: file)
        return file
    }
}

/// Copies the file named like the download's last path component from a folder.
nonisolated struct FolderDownloader: UpdateDownloading {
    let folder: URL

    func download(_ url: URL, to destination: URL) async throws -> URL {
        let file = destination.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.copyItem(at: folder.appendingPathComponent(url.lastPathComponent), to: file)
        return file
    }
}

nonisolated enum InstallOutcome: Equatable, Sendable {
    case installed(String)
    /// A check failed, so nothing was changed.
    case blocked([UpdateProblem])
    case failed(String)
}

/// Downloads a Sparkle update, checks it, and swaps it in, with the old copy in the Trash.
nonisolated struct UpdateInstaller: Sendable {
    var downloader: any UpdateDownloading = LiveUpdateDownloader()
    var commands: any CommandRunning = ProcessRunner(timeout: .seconds(120))
    var trash: any Trashing = LiveTrash()
    var facts: @Sendable (URL) -> UpdateFacts = { UpdateFacts.read($0) }

    @concurrent func install(_ app: SparkleApp, item: AppcastItem) async -> InstallOutcome {
        guard let url = item.url else { return .failed(String(localized: "The feed doesn't say where to download it.")) }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("Sammy Update \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let file = try await downloader.download(url, to: work)
            if let problem = UpdateVerifier.checkEdDSA(file: file, signature: item.edSignature, publicKey: app.publicKey) { return .blocked([problem]) }
            let name = app.app.url.deletingPathExtension().lastPathComponent
            guard let new = await UpdateVerifier.unpack(file, into: work.appendingPathComponent("Unpacked"), appName: name, commands: commands) else {
                return .failed(String(localized: "Sammy couldn't find the app in the download."))
            }
            let problems = UpdateVerifier.problems(new: facts(new), installed: facts(app.app.url))
            guard problems.isEmpty else { return .blocked(problems) }
            let trashed = try trash.trash(app.app.url)
            do {
                try FileManager.default.moveItem(at: new, to: app.app.url)
            } catch {
                // Puts the old copy back, so the app isn't left missing.
                try? trash.putBack(trashed, to: app.app.url)
                throw error
            }
            return .installed(item.displayVersion)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
