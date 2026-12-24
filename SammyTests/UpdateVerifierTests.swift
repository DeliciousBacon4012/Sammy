import CryptoKit
import XCTest
@testable import Sammy

/// The checks before an update is installed, with made-up apps and keys made here.
final class UpdateVerifierTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("UpdateVerifierTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    func testEdDSASignatureMustMatchTheAppsKey() throws {
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        let file = base.appendingPathComponent("App.zip")
        let data = Data("the update".utf8)
        try data.write(to: file)
        let signature = try key.signature(for: data).base64EncodedString()

        XCTAssertNil(UpdateVerifier.checkEdDSA(file: file, signature: signature, publicKey: publicKey))
        XCTAssertNil(UpdateVerifier.checkEdDSA(file: file, signature: nil, publicKey: nil))
        XCTAssertEqual(UpdateVerifier.checkEdDSA(file: file, signature: nil, publicKey: publicKey), .missingEdDSASignature)
        let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        XCTAssertEqual(UpdateVerifier.checkEdDSA(file: file, signature: signature, publicKey: other), .badEdDSASignature)
        try Data("changed".utf8).write(to: file)
        XCTAssertEqual(UpdateVerifier.checkEdDSA(file: file, signature: signature, publicKey: publicKey), .badEdDSASignature)
    }

    func testUpdateMustComeFromTheSameDeveloperAndBeNotarized() {
        let installed = UpdateFacts(bundleID: "com.example.App", version: "100", teamID: "ABCDE12345", isIntact: true, isNotarized: true)
        let good = UpdateFacts(bundleID: "com.example.App", version: "110", teamID: "ABCDE12345", isIntact: true, isNotarized: true)
        XCTAssertEqual(UpdateVerifier.problems(new: good, installed: installed), [])

        var other = good
        other.teamID = "ZZZZZ99999"
        XCTAssertEqual(UpdateVerifier.problems(new: other, installed: installed), [.differentDeveloper])
        other.teamID = nil
        XCTAssertEqual(UpdateVerifier.problems(new: other, installed: installed), [.differentDeveloper])

        var broken = good
        broken.isIntact = false
        broken.isNotarized = false
        XCTAssertEqual(UpdateVerifier.problems(new: broken, installed: installed), [.notIntact, .notNotarized])

        var older = good
        older.version = "90"
        older.bundleID = "com.example.Other"
        XCTAssertEqual(UpdateVerifier.problems(new: older, installed: installed), [.differentApp, .notNewer])

        var unnumbered = good
        unnumbered.version = nil
        XCTAssertEqual(UpdateVerifier.problems(new: unnumbered, installed: installed), [.unknownVersion])
    }

    func testADownloadIsNamedByWhatOpensIt() throws {
        let plain = try XCTUnwrap(URL(string: "https://example.com/App-2.zip"))
        let query = try XCTUnwrap(URL(string: "https://example.com/download?id=5"))
        XCTAssertEqual(LiveUpdateDownloader.fileName(for: plain, suggested: "Other.dmg"), "App-2.zip")
        XCTAssertEqual(LiveUpdateDownloader.fileName(for: query, suggested: "App-2.dmg"), "App-2.dmg")
        XCTAssertEqual(LiveUpdateDownloader.fileName(for: query, suggested: "../../App-2.dmg"), "App-2.dmg")
        XCTAssertEqual(LiveUpdateDownloader.fileName(for: query, suggested: nil), "download")
    }

    private func makeApp(_ name: String, in folder: URL) throws -> URL {
        let app = folder.appendingPathComponent("\(name).app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "com.example.\(name)", "CFBundleVersion": "2"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    func testUnpacksAZipAndFindsTheApp() async throws {
        let source = base.appendingPathComponent("Source")
        let app = try makeApp("Alpha", in: source)
        let runner = ProcessRunner(timeout: .seconds(30))
        let zip = base.appendingPathComponent("Alpha-2.zip")
        let made = await runner.run(.ditto, ["-c", "-k", "--keepParent", app.path, zip.path])
        XCTAssertEqual(made?.status, 0)

        let found = await UpdateVerifier.unpack(zip, into: base.appendingPathComponent("Unpacked"), appName: "Alpha", commands: runner)
        XCTAssertEqual(found?.lastPathComponent, "Alpha.app")
        let facts = try UpdateFacts.read(XCTUnwrap(found))
        XCTAssertEqual(facts.bundleID, "com.example.Alpha")
        XCTAssertEqual(facts.version, "2")
        // An unsigned app never passes.
        XCTAssertFalse(facts.isIntact)
        XCTAssertNil(facts.teamID)

        let unknown = base.appendingPathComponent("Alpha.tar.gz")
        try Data().write(to: unknown)
        let none = await UpdateVerifier.unpack(unknown, into: base.appendingPathComponent("Other"), appName: "Alpha", commands: runner)
        XCTAssertNil(none)
    }

    /// An installed Alpha 1, and a zip of Alpha 2 where the downloader finds it.
    private func makeUpdate() async throws -> (SparkleApp, AppcastItem, URL) {
        let installedFolder = base.appendingPathComponent("Applications")
        let installed = try makeApp("Alpha", in: installedFolder)
        let info: [String: Any] = ["CFBundleIdentifier": "com.example.Alpha", "CFBundleVersion": "1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: installed.appendingPathComponent("Contents/Info.plist"))
        let new = try makeApp("Alpha", in: base.appendingPathComponent("New"))
        let downloads = base.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let made = await ProcessRunner(timeout: .seconds(30)).run(.ditto, ["-c", "-k", "--keepParent", new.path, downloads.appendingPathComponent("Alpha-2.zip").path])
        XCTAssertEqual(made?.status, 0)
        let app = SparkleApp(app: AppInfo(url: installed, name: "Alpha", bundleID: "com.example.Alpha", version: "1"), bundleVersion: "1", feed: URL(string: "https://a.example/appcast.xml")!, publicKey: nil)
        let item = AppcastItem(version: "2", shortVersion: "2.0", url: URL(string: "https://a.example/Alpha-2.zip"), length: nil, edSignature: nil, minimumSystemVersion: nil, channel: nil, releaseNotes: nil)
        return (app, item, downloads)
    }

    private static let trusted: @Sendable (URL) -> UpdateFacts = { url in
        var facts = UpdateFacts.read(url)
        facts.teamID = "ABCDE12345"
        facts.isIntact = true
        facts.isNotarized = true
        return facts
    }

    func testInstallSwapsInTheNewVersionAndTrashesTheOld() async throws {
        let (app, item, downloads) = try await makeUpdate()
        let trash = FolderTrash(folder: base.appendingPathComponent("Trash"))
        let installer = UpdateInstaller(downloader: FolderDownloader(folder: downloads), commands: ProcessRunner(timeout: .seconds(30)), trash: trash, facts: Self.trusted)
        let outcome = await installer.install(app, item: item)
        XCTAssertEqual(outcome, .installed("2.0"))
        XCTAssertEqual(UpdateFacts.read(app.app.url).version, "2")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.folder.path).count, 1)
    }

    func testAnotherDevelopersUpdateIsNotInstalled() async throws {
        let (app, item, downloads) = try await makeUpdate()
        let trash = FolderTrash(folder: base.appendingPathComponent("Trash"))
        let installer = UpdateInstaller(downloader: FolderDownloader(folder: downloads), commands: ProcessRunner(timeout: .seconds(30)), trash: trash) { url in
            var facts = Self.trusted(url)
            if url.path.contains("Unpacked") { facts.teamID = "ZZZZZ99999" }
            return facts
        }
        let outcome = await installer.install(app, item: item)
        XCTAssertEqual(outcome, .blocked([.differentDeveloper]))
        XCTAssertEqual(UpdateFacts.read(app.app.url).version, "1")
        XCTAssertFalse(FileManager.default.fileExists(atPath: trash.folder.path))
    }

    func testAnUnsignedDownloadIsRefusedWhenTheAppHasAKey() async throws {
        let (app, item, downloads) = try await makeUpdate()
        let keyed = SparkleApp(app: app.app, bundleVersion: "1", feed: app.feed, publicKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString())
        let installer = UpdateInstaller(downloader: FolderDownloader(folder: downloads), commands: ProcessRunner(timeout: .seconds(30)), trash: FolderTrash(folder: base.appendingPathComponent("Trash")), facts: Self.trusted)
        let outcome = await installer.install(keyed, item: item)
        XCTAssertEqual(outcome, .blocked([.missingEdDSASignature]))
        XCTAssertEqual(UpdateFacts.read(app.app.url).version, "1")
    }

    /// Answers Homebrew's commands from a script and records them; runs nothing.
    private final class ScriptedBrew: CommandRunning, @unchecked Sendable {
        let cachePath: String
        private let lock = NSLock()
        private var _calls: [String] = []
        var calls: [String] { lock.withLock { _calls } }
        init(cachePath: String) { self.cachePath = cachePath }
        func run(_ tool: Tool, _ arguments: [String]) async -> CommandOutput? {
            lock.withLock { _calls.append(arguments.prefix(2).joined(separator: " ")) }
            switch arguments.first {
            case "info": return CommandOutput(status: 0, text: #"{"casks":[{"token":"alpha","artifacts":[{"uninstall":[]},{"app":["Alpha.app"]}]}]}"#)
            case "--cache": return CommandOutput(status: 0, text: "==> Downloading\n" + cachePath + "\n")
            default: return CommandOutput(status: 0, text: "")
            }
        }
    }

    func testHomebrewReadsTheCasksApp() {
        XCTAssertEqual(Homebrew.appName(fromInfo: #"{"casks":[{"artifacts":[{"app":["Firefox.app"]},{"zap":[]}]}]}"#), "Firefox.app")
        XCTAssertNil(Homebrew.appName(fromInfo: #"{"casks":[{"artifacts":[{"pkg":["Thing.pkg"]}]}]}"#))
    }

    func testHomebrewInstallsOnlyAfterTheChecksPass() async throws {
        let (app, _, downloads) = try await makeUpdate()
        let cask = CaskUpdate(token: "alpha", installed: "1", current: "2.0")
        let applications = app.app.url.deletingLastPathComponent()
        let unpack = ProcessRunner(timeout: .seconds(30))

        let brew = ScriptedBrew(cachePath: downloads.appendingPathComponent("Alpha-2.zip").path)
        let outcome = await Homebrew.upgrade(cask, tool: .brew, commands: brew, applications: applications, unpack: unpack, facts: Self.trusted)
        XCTAssertEqual(outcome, .installed("2.0"))
        XCTAssertEqual(brew.calls, ["info --cask", "fetch --cask", "--cache --cask", "upgrade --cask"])

        let refused = ScriptedBrew(cachePath: downloads.appendingPathComponent("Alpha-2.zip").path)
        let blocked = await Homebrew.upgrade(cask, tool: .brew, commands: refused, applications: applications, unpack: unpack) { url in
            var facts = Self.trusted(url)
            if url.path.contains("Sammy Update") { facts.isNotarized = false }
            return facts
        }
        XCTAssertEqual(blocked, .blocked([.notNotarized]))
        XCTAssertFalse(refused.calls.contains("upgrade --cask"))

        // An open app is left alone, before anything is downloaded.
        let running = ScriptedBrew(cachePath: downloads.appendingPathComponent("Alpha-2.zip").path)
        let open = await Homebrew.upgrade(cask, tool: .brew, commands: running, applications: applications, unpack: unpack,
                                          facts: Self.trusted, isOpen: { _ in true })
        XCTAssertEqual(open, .failed("Alpha is open. Quit it, then update it."))
        XCTAssertEqual(running.calls, ["info --cask"])
    }
}
