import Foundation

/// An installed app that came from the Mac App Store, which leaves a receipt inside it.
nonisolated struct StoreApp: Identifiable, Hashable, Sendable {
    var id: URL { app.url }
    let app: AppInfo
    let bundleID: String

    /// Nothing leaves the Mac.
    static func find(in apps: [AppInfo]) -> [StoreApp] {
        apps.compactMap { app in
            guard let bundleID = app.bundleID, FileManager.default.fileExists(atPath: app.url.appendingPathComponent("Contents/_MASReceipt/receipt").path) else { return nil }
            return StoreApp(app: app, bundleID: bundleID)
        }
    }
}

/// The App Store's newest version of an app.
nonisolated struct StoreRelease: Equatable, Sendable {
    let version: String
    let trackID: Int
    let minimumSystemVersion: String?

    /// Opens the app's page in the App Store, where it updates.
    var storeURL: URL { URL(string: "macappstore://apps.apple.com/app/id\(trackID)")! }
}

/// Apple's public lookup service, asked about one app at a time by its bundle identifier.
nonisolated enum AppStoreLookup {
    /// The Mac's own region, so the answer matches its App Store.
    static var country: String {
        Locale.current.region?.identifier.lowercased() ?? "us"
    }

    static func url(for bundleID: String, country: String = country) -> URL {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleID),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "entity", value: "macSoftware"),
        ]
        return components.url!
    }

    /// Nil when the App Store doesn't list the app, which happens when it's been removed or is
    /// sold in another region.
    static func parse(_ data: Data, bundleID: String) -> StoreRelease? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let result = results.first(where: { $0["bundleId"] as? String == bundleID }),
              let version = result["version"] as? String,
              let trackID = result["trackId"] as? Int
        else { return nil }
        return StoreRelease(version: version, trackID: trackID, minimumSystemVersion: result["minimumOsVersion"] as? String)
    }
}
