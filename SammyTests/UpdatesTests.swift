import XCTest
@testable import Sammy

/// Update checks against made-up apps and feeds from files; no update server is ever asked.
final class UpdatesTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("UpdatesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private static let feed = """
    <?xml version="1.0" encoding="utf-8"?>
    <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
      <channel>
        <item>
          <title>2.1</title>
          <sparkle:version>210</sparkle:version>
          <sparkle:shortVersionString>2.1</sparkle:shortVersionString>
          <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
          <sparkle:releaseNotesLink>https://a.example/notes/2.1</sparkle:releaseNotesLink>
          <enclosure url="https://a.example/App-2.1.zip" length="1234" type="application/octet-stream" sparkle:edSignature="c2ln"/>
        </item>
        <item>
          <title>2.2 beta</title>
          <sparkle:version>220</sparkle:version>
          <sparkle:channel>beta</sparkle:channel>
          <enclosure url="https://a.example/App-2.2b.zip" length="1300"/>
        </item>
        <item>
          <title>3.0</title>
          <sparkle:version>300</sparkle:version>
          <sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion>
          <enclosure url="https://a.example/App-3.0.zip" length="1400"/>
        </item>
        <item>
          <title>Old style</title>
          <enclosure url="https://a.example/App-1.0.zip" sparkle:version="100" sparkle:shortVersionString="1.0" length="900"/>
        </item>
      </channel>
    </rss>
    """

    func testVersionsCompareLikeSparkle() {
        XCTAssertTrue(Version.isNewer("1.10", than: "1.9"))
        XCTAssertTrue(Version.isNewer("2.0", than: "2.0b1"))
        XCTAssertTrue(Version.isNewer("2.0.1", than: "2.0"))
        XCTAssertTrue(Version.isNewer("2.0b2", than: "2.0b1"))
        XCTAssertFalse(Version.isNewer("1.0", than: "1.0"))
        XCTAssertFalse(Version.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(Version.isNewer("99", than: "100"))
    }

    func testAppcastPicksTheNewestReleaseThisMacCanRun() throws {
        let items = Appcast.parse(Data(Self.feed.utf8))
        XCTAssertEqual(items.map(\.version), ["210", "220", "300", "100"])
        XCTAssertEqual(items[3].shortVersion, "1.0")
        let newest = try XCTUnwrap(Appcast.newest(in: items, system: OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)))
        XCTAssertEqual(newest.version, "210")
        XCTAssertEqual(newest.displayVersion, "2.1")
        XCTAssertEqual(newest.url?.absoluteString, "https://a.example/App-2.1.zip")
        XCTAssertEqual(newest.length, 1234)
        XCTAssertEqual(newest.edSignature, "c2ln")
        XCTAssertEqual(newest.releaseNotes?.absoluteString, "https://a.example/notes/2.1")
        // Too old a Mac for 2.1 too: the old-style 1.0 is all that's left.
        XCTAssertEqual(Appcast.newest(in: items, system: OperatingSystemVersion(majorVersion: 13, minorVersion: 6, patchVersion: 0))?.version, "100")
    }

    private func makeApp(_ name: String, version: String, feed: String?) throws {
        let contents = base.appendingPathComponent("Apps/\(name).app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var info: [String: Any] = ["CFBundleIdentifier": "example.\(name)", "CFBundleVersion": version, "CFBundleShortVersionString": version, "CFBundlePackageType": "APPL"]
        if let feed { info["SUFeedURL"] = feed }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
    }

    @MainActor
    func testChecksOnlyWhenTurnedOn() async throws {
        try makeApp("Alpha", version: "200", feed: "https://a.example/appcast.xml")
        try makeApp("Beta", version: "500", feed: "https://b.example/appcast.xml")
        try makeApp("Gamma", version: "1", feed: "https://c.example/missing.xml")
        try makeApp("Plain", version: "1", feed: nil)
        try makeApp("Insecure", version: "1", feed: "http://d.example/appcast.xml")
        let feeds = base.appendingPathComponent("Feeds")
        try FileManager.default.createDirectory(at: feeds, withIntermediateDirectories: true)
        try Data(Self.feed.utf8).write(to: feeds.appendingPathComponent("a.example.xml"))
        try Data(Self.feed.utf8).write(to: feeds.appendingPathComponent("b.example.xml"))

        let defaults = try XCTUnwrap(UserDefaults(suiteName: base.appendingPathComponent("defaults").path))
        let model = UpdatesModel(fetcher: FolderFeedFetcher(folder: feeds), roots: [base.appendingPathComponent("Apps")], defaults: defaults)
        XCTAssertFalse(model.isEnabled)
        model.findApps()
        await model.waitUntilDone()
        XCTAssertEqual(model.apps?.map(\.app.name), ["Alpha", "Beta", "Gamma"])

        model.check()
        await model.waitUntilDone()
        XCTAssertTrue(model.results.isEmpty)
        XCTAssertNil(model.lastChecked)

        model.isEnabled = true
        XCTAssertTrue(defaults.bool(forKey: UpdatesModel.enabledKey))
        model.check()
        await model.waitUntilDone()
        let byName = Dictionary(uniqueKeysWithValues: (model.apps ?? []).map { ($0.app.name, model.results[$0.id]) })
        guard case .available(let item)?? = byName["Alpha"] else { return XCTFail("Alpha should have 2.1") }
        XCTAssertEqual(item.version, "210")
        XCTAssertEqual(byName["Beta"], .upToDate)
        guard case .failed?? = byName["Gamma"] else { return XCTFail("Gamma's feed is missing") }
        XCTAssertEqual(model.available.map(\.app.app.name), ["Alpha"])

        model.isEnabled = false
        XCTAssertTrue(model.results.isEmpty)
    }

    private static let outdated = """
    Warning: Some installed casks are deprecated.
    {"formulae":[{"name":"wget","installed_versions":["1.21"],"current_version":"1.24"}],"casks":[{"name":"vlc","installed_versions":["3.0.18"],"current_version":"3.0.21"},{"name":"firefox","installed_versions":["120.0"],"current_version":"133.0"}]}
    """

    func testHomebrewListsOnlyCasks() {
        let casks = Homebrew.parse(Self.outdated)
        XCTAssertEqual(casks, [CaskUpdate(token: "firefox", installed: "120.0", current: "133.0"), CaskUpdate(token: "vlc", installed: "3.0.18", current: "3.0.21")])
        XCTAssertNil(Homebrew.parse("Error: no such command"))
        XCTAssertEqual(Homebrew.parse("{\"formulae\":[],\"casks\":[]}"), [])
    }

    private final class RecordingRunner: CommandRunning, @unchecked Sendable {
        let text: String
        private let lock = NSLock()
        private var _calls: [[String]] = []
        var calls: [[String]] { lock.withLock { _calls } }
        init(text: String) { self.text = text }
        func run(_ tool: Tool, _ arguments: [String]) async -> CommandOutput? {
            lock.withLock { _calls.append([tool.rawValue] + arguments) }
            return CommandOutput(status: 0, text: text)
        }
    }

    @MainActor
    func testHomebrewIsAskedOnlyWhenTurnedOn() async throws {
        let runner = RecordingRunner(text: Self.outdated)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: base.appendingPathComponent("defaults").path))
        let model = UpdatesModel(fetcher: FolderFeedFetcher(folder: base), roots: [base], defaults: defaults, brewTool: .brew, brew: runner)
        model.check()
        await model.waitUntilDone()
        XCTAssertTrue(runner.calls.isEmpty)
        XCTAssertNil(model.casks)

        model.isEnabled = true
        model.check()
        await model.waitUntilDone()
        XCTAssertEqual(runner.calls, [["/opt/homebrew/bin/brew", "outdated", "--cask", "--json=v2"]])
        XCTAssertEqual(model.casks?.map(\.token), ["firefox", "vlc"])
        XCTAssertFalse(model.brewFailed)

        model.isEnabled = false
        XCTAssertNil(model.casks)
    }

    func testHomebrewRunsWithoutUpdatingOrAnalytics() {
        XCTAssertEqual(Homebrew.runner.environment["HOMEBREW_NO_AUTO_UPDATE"], "1")
        XCTAssertEqual(Homebrew.runner.environment["HOMEBREW_NO_ANALYTICS"], "1")
    }

    func testAppStoreLookupReadsTheMatchingApp() throws {
        let url = AppStoreLookup.url(for: "com.example.Notes", country: "gb")
        XCTAssertEqual(url.absoluteString, "https://itunes.apple.com/lookup?bundleId=com.example.Notes&country=gb&entity=macSoftware")
        let json = #"{"resultCount":1,"results":[{"bundleId":"com.example.Notes","version":"4.2","trackId":123456,"minimumOsVersion":"13.0"}]}"#
        XCTAssertEqual(AppStoreLookup.parse(Data(json.utf8), bundleID: "com.example.Notes"), StoreRelease(version: "4.2", trackID: 123456, minimumSystemVersion: "13.0"))
        XCTAssertNil(AppStoreLookup.parse(Data(json.utf8), bundleID: "com.example.Other"))
        XCTAssertNil(AppStoreLookup.parse(Data(#"{"resultCount":0,"results":[]}"#.utf8), bundleID: "com.example.Notes"))
        XCTAssertEqual(StoreRelease(version: "1", trackID: 42, minimumSystemVersion: nil).storeURL.absoluteString, "macappstore://apps.apple.com/app/id42")
    }

    @MainActor
    func testAppStoreAppsAreCheckedOnlyWhenTurnedOn() async throws {
        for (name, version) in [("Notes", "4.0"), ("Clock", "2.0"), ("Gone", "1.0")] {
            try makeApp(name, version: version, feed: nil)
            let receipt = base.appendingPathComponent("Apps/\(name).app/Contents/_MASReceipt")
            try FileManager.default.createDirectory(at: receipt, withIntermediateDirectories: true)
            try Data().write(to: receipt.appendingPathComponent("receipt"))
        }
        try makeApp("Plain", version: "1", feed: nil)
        let answers = base.appendingPathComponent("Answers")
        try FileManager.default.createDirectory(at: answers, withIntermediateDirectories: true)
        try Data(#"{"results":[{"bundleId":"example.Notes","version":"4.2","trackId":1}]}"#.utf8).write(to: answers.appendingPathComponent("example.Notes.json"))
        try Data(#"{"results":[{"bundleId":"example.Clock","version":"2.0","trackId":2}]}"#.utf8).write(to: answers.appendingPathComponent("example.Clock.json"))
        try Data(#"{"results":[]}"#.utf8).write(to: answers.appendingPathComponent("example.Gone.json"))

        let defaults = try XCTUnwrap(UserDefaults(suiteName: base.appendingPathComponent("defaults").path))
        let model = UpdatesModel(fetcher: FolderFeedFetcher(folder: answers), roots: [base.appendingPathComponent("Apps")], defaults: defaults, brewTool: nil)
        model.findApps()
        await model.waitUntilDone()
        XCTAssertEqual(model.storeApps.map(\.app.name), ["Clock", "Gone", "Notes"])
        model.check()
        await model.waitUntilDone()
        XCTAssertTrue(model.storeResults.isEmpty)

        model.isEnabled = true
        model.check()
        await model.waitUntilDone()
        let byName = Dictionary(uniqueKeysWithValues: model.storeApps.map { ($0.app.name, model.storeResults[$0.id]) })
        XCTAssertEqual(byName["Notes"], .available(StoreRelease(version: "4.2", trackID: 1, minimumSystemVersion: nil)))
        XCTAssertEqual(byName["Clock"], .upToDate)
        XCTAssertEqual(byName["Gone"], .notListed)
    }
}
