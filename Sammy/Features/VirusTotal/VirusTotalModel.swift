import Foundation
import Observation
import OSLog

/// VirusTotal with the user's own key: lookups go one at a time within the key's allowance,
/// and each file's answer is kept for the session. Off until a key is saved.
@Observable
final class VirusTotalModel {
    private(set) var hasKey: Bool
    /// Answers by SHA-256.
    private(set) var results: [String: VirusTotalResult] = [:]
    /// Lookups waiting their turn, counting the one going now.
    private(set) var waiting = 0
    /// The last answer for each file checked from a row, including a full allowance or a bad key.
    private(set) var outcomes: [URL: VirusTotalResult] = [:]
    /// Files being read or looked up from a row.
    private(set) var checking: Set<URL> = []
    /// Files being sent, and files sent this session, whose answer takes a few minutes.
    private(set) var uploading: Set<URL> = []
    private(set) var uploaded: Set<URL> = []
    /// Why a file couldn't be sent.
    private(set) var uploadFailures: [URL: VirusTotalUpload] = [:]
    /// Files that couldn't be read to make their fingerprint.
    private(set) var unreadable: Set<URL> = []

    @ObservationIgnored private let client: VirusTotalClient
    @ObservationIgnored private let store: any VirusTotalKeyStoring
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let allowance = VirusTotalAllowance()
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored var now: @MainActor () -> Date = { .now }
    @ObservationIgnored var pause: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    private enum Keys {
        /// When recent lookups went, for the allowance.
        static let times = "virusTotal.lookupTimes"
    }

    init(client: VirusTotalClient, store: any VirusTotalKeyStoring, defaults: UserDefaults = .standard) {
        self.client = client
        self.store = store
        self.defaults = defaults
        hasKey = store.read() != nil
    }

    /// A VirusTotal key is 64 hex digits.
    static func isValidKey(_ key: String) -> Bool {
        key.count == 64 && key.allSatisfy(\.isHexDigit)
    }

    /// Saves a key that looks right; false otherwise or when the Keychain refused.
    @discardableResult
    func saveKey(_ key: String) -> Bool {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidKey(key), store.save(key) else { return false }
        hasKey = true
        results = [:]
        outcomes = [:]
        return true
    }

    func removeKey() {
        store.save(nil)
        hasKey = false
        outcomes = [:]
    }

    /// The file VirusTotal should see for this one: an app's main program, or the file itself,
    /// as a plain file URL so the same file always matches (a bundle's may have a base URL).
    nonisolated static func program(for url: URL) -> URL {
        let file = url.pathExtension == "app" ? (Bundle(url: url)?.executableURL ?? url) : url
        return URL(filePath: file.standardizedFileURL.path(percentEncoded: false))
    }

    /// Checks a file from a row, keeping the answer for the row to show.
    func checkFile(_ file: URL) async {
        let url = Self.program(for: file)
        guard hasKey, !checking.contains(url) else { return }
        checking.insert(url)
        defer { checking.remove(url) }
        unreadable.remove(url)
        guard let hash = await Self.hash(url) else {
            unreadable.insert(url)
            outcomes[url] = nil
            return
        }
        let result = await check(sha256: hash)
        outcomes[url] = result
        if case .found = result { uploaded.remove(url) }
    }

    /// Sends the file itself, in turn with lookups. The caller has asked the user first.
    func upload(_ file: URL) async -> VirusTotalUpload {
        let url = Self.program(for: file)
        guard hasKey, !uploading.contains(url) else { return .failed }
        uploading.insert(url)
        defer { uploading.remove(url) }
        uploadFailures[url] = nil
        let result = await inTurn { [weak self] () -> VirusTotalUpload in
            guard let self, let key = self.store.read() else { return .badKey }
            guard await self.takeSlot() else { return .limited }
            return await self.client.upload(url, key: key)
        }
        if result == .sent {
            uploaded.insert(url)
            // The next check asks again instead of repeating "never seen".
            if let hash = await Self.hash(url) { results[hash] = nil }
            outcomes[url] = nil
        } else {
            uploadFailures[url] = result
        }
        return result
    }

    /// Looks up a file by its SHA-256; nil without a key or when the file can't be read.
    func check(_ url: URL) async -> VirusTotalResult? {
        guard hasKey, let hash = await Self.hash(url) else { return nil }
        return await check(sha256: hash)
    }

    /// Answers from earlier come back at once; new ones wait their turn.
    func check(sha256: String) async -> VirusTotalResult {
        let hash = sha256.lowercased()
        if let known = results[hash] { return known }
        return await inTurn { [weak self] in await self?.lookUp(hash) ?? .failed }
    }

    /// Runs requests one at a time, in the order they were asked for.
    private func inTurn<T: Sendable>(_ work: @escaping @MainActor () async -> T) async -> T {
        let previous = last
        waiting += 1
        let task = Task { @MainActor () -> T in
            await previous?.value
            return await work()
        }
        last = Task { _ = await task.value }
        let result = await task.value
        waiting -= 1
        return result
    }

    /// Waits for the allowance and counts the request; false once the day's is used up.
    private func takeSlot() async -> Bool {
        var times = (defaults.array(forKey: Keys.times) as? [Double] ?? []).map(Date.init(timeIntervalSince1970:))
        guard let slot = allowance.nextSlot(after: times, now: now()) else { return false }
        let wait = slot.timeIntervalSince(now())
        if wait > 0 { await pause(.seconds(wait)) }
        times = times.filter { now().timeIntervalSince($0) < 86_400 } + [now()]
        defaults.set(times.map(\.timeIntervalSince1970), forKey: Keys.times)
        return true
    }

    private func lookUp(_ hash: String) async -> VirusTotalResult {
        if let known = results[hash] { return known }
        guard let key = store.read() else { return .badKey }
        guard await takeSlot() else { return .limited }
        let result = await client.lookup(sha256: hash, key: key)
        // A full allowance or a bad key may pass; anything else is the file's answer.
        if case .found = result { results[hash] = result }
        if result == .unknown { results[hash] = result }
        return result
    }

    @concurrent private static func hash(_ url: URL) async -> String? { FileHasher.hash(url) }
}

/// Keeps the key in memory, for tests and dry runs, which never touch the Keychain.
nonisolated final class MemoryKeyStore: VirusTotalKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var key: String?

    init(_ key: String? = nil) { self.key = key }

    func read() -> String? { lock.withLock { key } }

    @discardableResult
    func save(_ key: String?) -> Bool {
        lock.withLock { self.key = key }
        return true
    }
}

/// A dry run's VirusTotal: a hash starting with "f" is flagged by 5 of 70, one starting with
/// "0" was never seen, and anything else is clean; an upload is taken. Nothing is sent.
nonisolated struct DryRunFetcher: HTTPFetching {
    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if request.httpMethod == "POST" {
            Log.apply.info("Dry run: would upload \(request.httpBody?.count ?? 0, privacy: .public) bytes to VirusTotal")
            return (Data(#"{"data":{"type":"analysis","id":"dry-run"}}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let hash = request.url?.lastPathComponent ?? ""
        let status = hash.hasPrefix("0") ? 404 : 200
        let malicious = hash.hasPrefix("f") ? 5 : 0
        let body = #"{"data":{"attributes":{"last_analysis_stats":{"malicious":\#(malicious),"suspicious":0,"undetected":\#(70 - malicious),"harmless":0}}}}"#
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}
