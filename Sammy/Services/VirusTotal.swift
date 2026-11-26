import Foundation
import Security

/// What VirusTotal says about a file, looked up by its SHA-256 alone. The file itself is
/// never sent by a lookup.
nonisolated struct VirusTotalReport: Hashable, Sendable {
    var malicious: Int
    var suspicious: Int
    /// Scanners that looked and found nothing, or called it harmless.
    var clean: Int
    var name: String?
    var sha256: String

    var flagged: Int { malicious + suspicious }
    var total: Int { flagged + clean }
    var link: URL? { URL(string: "https://www.virustotal.com/gui/file/\(sha256)") }
}

nonisolated enum VirusTotalResult: Hashable, Sendable {
    case found(VirusTotalReport)
    /// VirusTotal has never seen the file.
    case unknown
    /// The key's allowance ran out: 4 a minute, 500 a day on a free key.
    case limited
    case badKey
    case failed
}

/// The user's own VirusTotal API key, kept in the Keychain.
nonisolated protocol VirusTotalKeyStoring: Sendable {
    func read() -> String?
    /// Saves the key, or removes it when nil.
    @discardableResult func save(_ key: String?) -> Bool
}

nonisolated struct KeychainKeyStore: VirusTotalKeyStoring {
    var service = "io.github.deliciousbacon4012.Sammy.VirusTotal"
    var account = "api-key"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func read() -> String? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func save(_ key: String?) -> Bool {
        SecItemDelete(query as CFDictionary)
        guard let key, !key.isEmpty else { return true }
        var item = query
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

nonisolated protocol HTTPFetching: Sendable {
    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// An ephemeral session: no cookies, no cache, nothing kept between lookups.
nonisolated struct LiveFetcher: HTTPFetching {
    private static let session = URLSession(configuration: .ephemeral)

    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

nonisolated struct VirusTotalClient: Sendable {
    let fetcher: any HTTPFetching

    /// Looks up a SHA-256 with GET /api/v3/files/{hash}.
    func lookup(sha256: String, key: String) async -> VirusTotalResult {
        guard sha256.count == 64, sha256.allSatisfy(\.isHexDigit),
              let url = URL(string: "https://www.virustotal.com/api/v3/files/\(sha256.lowercased())") else { return .failed }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(key, forHTTPHeaderField: "x-apikey")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await fetcher.fetch(request) else { return .failed }
        switch response.statusCode {
        case 200: return Self.report(data, sha256: sha256.lowercased()).map(VirusTotalResult.found) ?? .failed
        case 404: return .unknown
        case 429: return .limited
        case 401, 403: return .badKey
        default: return .failed
        }
    }

    /// `data.attributes.last_analysis_stats`, and the name it's best known by.
    static func report(_ data: Data, sha256: String) -> VirusTotalReport? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let attributes = (json["data"] as? [String: Any])?["attributes"] as? [String: Any],
              let stats = attributes["last_analysis_stats"] as? [String: Int] else { return nil }
        return VirusTotalReport(malicious: stats["malicious"] ?? 0, suspicious: stats["suspicious"] ?? 0,
                                clean: (stats["undetected"] ?? 0) + (stats["harmless"] ?? 0),
                                name: attributes["meaningful_name"] as? String, sha256: sha256)
    }
}

/// Keeps lookups within a free key's allowance: 4 a minute and 500 a day. The day's count is
/// kept in the defaults, so quitting doesn't reset it.
nonisolated struct VirusTotalAllowance: Sendable {
    var perMinute = 4
    var perDay = 500

    /// When the next lookup may go, given the times of earlier ones; nil when today's are used up.
    func nextSlot(after times: [Date], now: Date, calendar: Calendar = .current) -> Date? {
        let today = times.filter { calendar.isDate($0, inSameDayAs: now) }
        guard today.count < perDay else { return nil }
        let lastMinute = times.filter { now.timeIntervalSince($0) < 60 }.sorted()
        guard lastMinute.count >= perMinute else { return now }
        return lastMinute[lastMinute.count - perMinute].addingTimeInterval(60)
    }
}
