import XCTest
@testable import Sammy

@MainActor
final class PluginTests: XCTestCase {
    private var folder: URL!
    private var home: URL!
    private var system: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyPlugins-\(UUID().uuidString)")
        home = folder.appendingPathComponent("home")
        system = folder.appendingPathComponent("SystemLibrary")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // A suite named by a file path keeps test defaults out of ~/Library/Preferences.
        suite = folder.appendingPathComponent("defaults").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    /// A bundle with an Info.plist, or a bare one when `info` is empty.
    private func bundle(_ url: URL, _ info: [String: String] = [:]) throws {
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        if !info.isEmpty {
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        }
    }

    private var userLibrary: URL { home.appendingPathComponent("Library") }

    private let pluginKitLines = [
        "+    com.example.blocker(2.1)\tA1B2C3D4-0000-0000-0000-000000000000\t2026-01-01 10:00:00 +0000\t/Applications/Example.app/Contents/PlugIns/Example Blocker.appex",
        "     com.apple.Safari.builtin(1.0)\tA1B2C3D4-0000-0000-0000-000000000001\t2026-01-01 10:00:00 +0000\t/System/Library/Thing.app/Contents/PlugIns/Builtin.appex",
        "  (no matches)",
    ].joined(separator: "\n")

    /// Plug-ins in both Libraries are listed by kind; Apple's, and files that aren't plug-ins, aren't.
    func testFindsPluginsInBothLibraries() throws {
        try bundle(userLibrary.appendingPathComponent("Audio/Plug-Ins/VST3/Pro-Q.vst3"), ["CFBundleIdentifier": "com.fabfilter.proq", "CFBundleShortVersionString": "3.2"])
        try bundle(system.appendingPathComponent("Audio/Plug-Ins/HAL/ParrotAudioPlugin.driver"), ["CFBundleIdentifier": "com.apple.audio.ParrotAudioPlugin"])
        try bundle(system.appendingPathComponent("QuickLook/Markdown.qlgenerator"), ["CFBundleIdentifier": "com.example.markdown"])
        try bundle(userLibrary.appendingPathComponent("Services/Claude - ask.workflow"))
        try FileManager.default.createDirectory(at: userLibrary.appendingPathComponent("Spotlight/ExtensionsCache"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: userLibrary.appendingPathComponent("Services/notes.txt"))

        let found = PluginFinder.find(home: home, system: system, safari: [])
        XCTAssertEqual(found.map(\.name), ["Pro-Q", "Markdown", "Claude - ask"])
        XCTAssertEqual(found.map(\.kind), [.audio, .quickLook, .services])
        XCTAssertEqual(found.map(\.detail), ["VST3 · Version 3.2 · com.fabfilter.proq", "com.example.markdown", "Quick Action"])
    }

    func testReadsSafariExtensions() {
        let found = PluginFinder.safariExtensions(fromPluginKit: pluginKitLines)
        XCTAssertEqual(found.map(\.name), ["Example Blocker"], "Apple's are left out")
        XCTAssertEqual(found.first?.app, "Example")
        XCTAssertEqual(found.first?.version, "2.1")
        XCTAssertEqual(found.first?.bundleID, "com.example.blocker")
        XCTAssertEqual(found.first?.kind, .safari)
        XCTAssertTrue(PluginFinder.safariExtensions(fromPluginKit: "  (no matches)").isEmpty)
    }

    /// Nothing starts ticked; Safari extensions can't be moved on their own; a system plug-in macOS
    /// won't let Sammy move waits for one administrator password, then everything comes back.
    func testMovesPluginsToTheTrashAndPutsThemBack() async throws {
        let user = userLibrary.appendingPathComponent("QuickLook/Markdown.qlgenerator")
        let shared = system.appendingPathComponent("Screen Savers/Aerial.saver")
        try bundle(user, ["CFBundleIdentifier": "com.example.markdown"])
        try bundle(shared, ["CFBundleIdentifier": "com.example.aerial"])
        let commands = FakeCommands()
        commands.set(.pluginkit, ["-mAv", "-p", "com.apple.Safari.web-extension"], pluginKitLines)
        commands.set(.pluginkit, ["-mAv", "-p", "com.apple.Safari.content-blocker"], pluginKitLines)

        let admin = FakeAdminRunner()
        let trash = FakeTrash(folder: folder.appendingPathComponent("Trash"))
        let services = AppsServices(trash: trash, admin: admin, running: FakeRunningApps(), log: RemovalLog(url: nil), hasFullDiskAccess: false, isDryRun: false)
        let apps = AppsModel(services: services, roots: [], locations: [], defaults: defaults)
        let model = PluginsModel(apps: apps, home: home, system: system, runner: commands)

        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.items.map(\.name), ["Markdown", "Aerial", "Example Blocker"], "Each extension once, though two kinds list it")
        XCTAssertEqual(model.sections.map(\.kind), [.quickLook, .screenSavers, .safari])
        XCTAssertTrue(model.chosen.isEmpty, "Nothing starts ticked")
        XCTAssertNotNil(model.totalSize, "Safari extensions aren't measured")

        // As the finder spells it, which may start with /private.
        trash.refused = [try XCTUnwrap(model.items.first { $0.name == "Aerial" }).url.path]
        model.chosen = Set(model.items.map(\.url))
        await model.remove()
        await model.waitForFinding()
        XCTAssertNil(apps.errorMessage)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.folder.path), ["Markdown.qlgenerator"])
        XCTAssertEqual(admin.calls.count, 1, "The refused screen saver went to the administrator")
        XCTAssertEqual(admin.calls.first?.steps.count, 1)
        XCTAssertEqual(apps.removals.map(\.appName), ["Plug-ins"])
        XCTAssertEqual(apps.removals.first?.items.count, 2, "The Safari extension stayed with its app")
        XCTAssertEqual(model.items.map(\.name), ["Aerial", "Example Blocker"], "The fake administrator moved nothing on disk")

        await apps.putBack(try XCTUnwrap(apps.removals.first))
        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.items.map(\.name), ["Markdown", "Aerial", "Example Blocker"], "Back where they were")
    }

    /// A system plug-in outside the plug-in folders is never handed to the administrator.
    func testAdministratorMovesOnlyFromPluginFolders() async throws {
        let elsewhere = Leftover(url: system.appendingPathComponent("Somewhere/Thing.plugin"), kind: .support, needsAdmin: true)
        let admin = FakeAdminRunner()
        let services = AppsServices(trash: FakeTrash(folder: folder.appendingPathComponent("Trash")), admin: admin, running: FakeRunningApps(), log: RemovalLog(url: nil), hasFullDiskAccess: false, isDryRun: false)
        let apps = AppsModel(services: services, roots: [], locations: [], defaults: defaults)
        await apps.moveToTrash([elsewhere], label: "Plug-ins", prompt: "", safeFolders: PluginFinder.systemFolders(system))
        XCTAssertTrue(admin.calls.isEmpty)
        XCTAssertNotNil(apps.errorMessage)
    }
}
