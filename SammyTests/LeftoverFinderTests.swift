import XCTest
@testable import Sammy

final class LeftoverFinderTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("SammyLeftovers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    /// Only the folders inside the test's home, never the real ones.
    private var locations: [LeftoverLocation] {
        LeftoverLocation.standard(home: home).filter { $0.url.path.hasPrefix(home.path) }
    }

    private func make(_ paths: [String]) throws {
        for path in paths {
            let url = home.appendingPathComponent("Library").appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if url.pathExtension.isEmpty || url.pathExtension == "savedState" {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            } else {
                try Data("x".utf8).write(to: url)
            }
        }
    }

    private func identity(_ name: String, _ ids: [String], team: String? = nil, groups: [String] = []) -> AppIdentity {
        AppIdentity(url: URL(fileURLWithPath: "/Applications/\(ids[0]).app"), name: name, bundleIDs: ids, teamID: team, appGroups: groups, isApple: false)
    }

    private func names(_ found: [Leftover]) -> [String] {
        found.map { $0.url.lastPathComponent }.sorted()
    }

    func testEachLevelFindsMore() throws {
        try make([
            "Application Support/Firefox",
            "Application Support/Firefox Sync Data",
            "Application Support/Mozilla",
            "Caches/org.mozilla.firefox",
            "Caches/com.apple.Safari",
            "Preferences/org.mozilla.firefox.plist",
            "Saved Application State/org.mozilla.firefox.savedState",
            "Group Containers/43AQ936H96.org.mozilla.shared",
            "Logs/DiagnosticReports/Firefox-2026-11-19-101500.ips",
            "Logs/DiagnosticReports/Other-2026-11-19-101500.ips",
        ])
        let firefox = identity("Firefox", ["org.mozilla.firefox"], team: "43AQ936H96")
        let others = [identity("Zebra", ["com.example.zebra"], team: "ZZZZZZZZZZ")]

        let strict = LeftoverFinder.find(for: firefox, among: others, strictness: .strict, locations: locations)
        XCTAssertEqual(names(strict), ["org.mozilla.firefox", "org.mozilla.firefox.plist", "org.mozilla.firefox.savedState"])

        let enhanced = LeftoverFinder.find(for: firefox, among: others, strictness: .enhanced, locations: locations)
        XCTAssertEqual(names(enhanced), ["43AQ936H96.org.mozilla.shared", "Firefox", "Firefox-2026-11-19-101500.ips",
                                         "org.mozilla.firefox", "org.mozilla.firefox.plist", "org.mozilla.firefox.savedState"])
        XCTAssertFalse(enhanced.contains { $0.isPartial })

        let deep = LeftoverFinder.find(for: firefox, among: others, strictness: .deep, locations: locations)
        XCTAssertEqual(deep.filter(\.isPartial).map(\.url.lastPathComponent), ["Firefox Sync Data"], "Partial matches are flagged; Mozilla and Apple's files never match")
        XCTAssertEqual(deep.count, enhanced.count + 1)
        XCTAssertEqual(deep.first?.kind, .support, "Sorted by kind")
    }

    func testAnotherAppsBetterClaimWins() throws {
        try make([
            "Preferences/com.example.app.plist",
            "Preferences/com.example.app.pro.plist",
            "Group Containers/TEAM123456.shared",
            "Application Support/Notes Plus",
        ])
        let app = identity("Notes Plus", ["com.example.app"], team: "TEAM123456")
        let pro = identity("Notes Plus", ["com.example.app.pro"], team: "TEAM123456")

        let found = LeftoverFinder.find(for: app, among: [pro], strictness: .deep, locations: locations)
        XCTAssertEqual(names(found), ["com.example.app.plist"], "The longer ID owns its file; a shared team ID and a shared name prove nothing")
    }

    func testSharedIDsAndProtectedNamesNeverMatch() throws {
        try make(["Caches/org.sparkle-project.Sparkle", "Application Support/Developer", "Caches/com.example.shared.cache"])
        let developer = identity("Developer", ["developer.apple.wwdc-Release", "com.example.shared"])
        let other = identity("Other", ["com.example.other", "com.example.shared"])

        XCTAssertTrue(LeftoverFinder.find(for: developer, among: [other], strictness: .deep, locations: locations).isEmpty)
    }

    func testNormalizedNames() {
        XCTAssertEqual(LeftoverFinder.normalized("Elmedia Video Player"), "elmediavideoplayer")
        XCTAssertEqual(LeftoverFinder.normalized("Arkham | The Source"), "arkhamthesource")
    }
}
