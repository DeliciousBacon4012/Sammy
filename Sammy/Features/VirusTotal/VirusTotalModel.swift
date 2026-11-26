import Foundation
import Observation

/// VirusTotal with the user's own key: lookups go one at a time within the key's allowance,
/// and each file's answer is kept for the session. Off until a key is saved.
@Observable
final class VirusTotalModel {
    private(set) var hasKey: Bool
    /// Answers by SHA-256.
    private(set) var results: [String: VirusTotalResult] = [:]
    /// Lookups waiting their turn, counting the one going now.
    private(set) var waiting = 0

    @ObservationIgnored private let client: VirusTotalClient
    @ObservationIgnored private let store: any VirusTotalKeyStoring
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let allowance = VirusTotalAllowance()
    @ObservationIgnored private var last: Task<VirusTotalResult, Never>?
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
        return true
    }

    func removeKey() {
        store.save(nil)
        hasKey = false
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
        let previous = last
        waiting += 1
        let task = Task { @MainActor [weak self] () -> VirusTotalResult in
            _ = await previous?.value
            return await self?.lookUp(hash) ?? .failed
        }
        last = task
        let result = await task.value
        waiting -= 1
        return result
    }

    private func lookUp(_ hash: String) async -> VirusTotalResult {
        if let known = results[hash] { return known }
        guard let key = store.read() else { return .badKey }
        var times = (defaults.array(forKey: Keys.times) as? [Double] ?? []).map(Date.init(timeIntervalSince1970:))
        guard let slot = allowance.nextSlot(after: times, now: now()) else { return .limited }
        let wait = slot.timeIntervalSince(now())
        if wait > 0 { await pause(.seconds(wait)) }
        times = times.filter { now().timeIntervalSince($0) < 86_400 } + [now()]
        defaults.set(times.map(\.timeIntervalSince1970), forKey: Keys.times)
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
/// "0" was never seen, and anything else is clean. Nothing is sent.
nonisolated struct DryRunFetcher: HTTPFetching {
    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let hash = request.url?.lastPathComponent ?? ""
        let status = hash.hasPrefix("0") ? 404 : 200
        let malicious = hash.hasPrefix("f") ? 5 : 0
        let body = #"{"data":{"attributes":{"last_analysis_stats":{"malicious":\#(malicious),"suspicious":0,"undetected":\#(70 - malicious),"harmless":0}}}}"#
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}
