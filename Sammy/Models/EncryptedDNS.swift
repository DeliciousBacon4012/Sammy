import Foundation

/// A service that answers website lookups over HTTPS, so the network can't read or change them.
nonisolated enum EncryptedDNS: String, CaseIterable, Identifiable, Sendable {
    case quad9, cloudflare

    var id: Self { self }

    /// The services' own names, the same in every language.
    var title: String {
        switch self {
        case .quad9: "Quad9"
        case .cloudflare: "Cloudflare"
        }
    }

    private var serverURL: String {
        switch self {
        case .quad9: "https://dns.quad9.net/dns-query"
        case .cloudflare: "https://cloudflare-dns.com/dns-query"
        }
    }

    private var addresses: [String] {
        switch self {
        case .quad9: ["9.9.9.9", "149.112.112.112", "2620:fe::fe", "2620:fe::9"]
        case .cloudflare: ["1.1.1.1", "1.0.0.1", "2606:4700:4700::1111", "2606:4700:4700::1001"]
        }
    }

    /// Every service's profile has the same identifier, so a new one replaces the last.
    static let profileIdentifier = "app.sammy.encrypted-dns"
    private var payloadIdentifier: String { "\(Self.profileIdentifier).\(rawValue)" }

    /// The profile macOS installs once it's approved in System Settings. macOS takes this
    /// payload only for the whole Mac, hence the System scope.
    func profile(uuid: UUID = UUID(), payloadUUID: UUID = UUID()) throws -> Data {
        let name = String(localized: "Encrypted DNS (\(title))")
        let payload: [String: Any] = [
            "PayloadType": "com.apple.dnsSettings.managed",
            "PayloadIdentifier": payloadIdentifier,
            "PayloadUUID": payloadUUID.uuidString,
            "PayloadVersion": 1,
            "PayloadDisplayName": name,
            "DNSSettings": ["DNSProtocol": "HTTPS", "ServerURL": serverURL, "ServerAddresses": addresses] as [String: Any],
        ]
        let profile: [String: Any] = [
            "PayloadType": "Configuration",
            "PayloadIdentifier": Self.profileIdentifier,
            "PayloadUUID": uuid.uuidString,
            "PayloadVersion": 1,
            "PayloadScope": "System",
            "PayloadDisplayName": name,
            "PayloadDescription": String(localized: "Made by Sammy. Sends website lookups to \(title) encrypted. Remove it here to go back."),
            "PayloadContent": [payload],
        ]
        return try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
    }

    /// The service whose profile is installed, from `system_profiler SPConfigurationProfileDataType -json`.
    static func installed(fromSystemProfiler text: String) -> EncryptedDNS? {
        allCases.first { text.contains("\"\($0.payloadIdentifier)\"") }
    }
}
