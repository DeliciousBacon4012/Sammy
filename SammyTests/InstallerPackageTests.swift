import XCTest
@testable import Sammy

@MainActor
final class InstallerPackageTests: XCTestCase {
    private var folder: URL!
    /// Stands in for the disk's root.
    private var root: URL!
    private var receipts: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyPackages-\(UUID().uuidString)")
        root = folder.appendingPathComponent("root")
        receipts = root.appendingPathComponent("private/var/db/receipts")
        try FileManager.default.createDirectory(at: receipts, withIntermediateDirectories: true)
        // A suite named by a file path keeps test defaults out of ~/Library/Preferences.
        suite = folder.appendingPathComponent("defaults").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }

    private func receipt(_ id: String, prefix: String, version: String = "1.0") throws {
        let plist: [String: Any] = ["PackageIdentifier": id, "PackageVersion": version, "InstallPrefixPath": prefix, "InstallDate": Date(timeIntervalSince1970: 1_790_000_000)]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: receipts.appendingPathComponent("\(id).plist"))
        try Data("bom".utf8).write(to: receipts.appendingPathComponent("\(id).bom"))
    }

    /// The paths below `root`, for comparing.
    private func relative(_ urls: [URL]) -> [String] {
        let base = root.resolvingSymlinksInPath().path + "/"
        return urls.map { $0.resolvingSymlinksInPath().path.replacingOccurrences(of: base, with: "") }.sorted()
    }

    /// An app counts as a whole even after it updated itself; a folder only when everything in it
    /// came from the package; shared folders, macOS's folders, links like /etc, and what's gone never.
    func testOffersOnlyWhatThePackageAlonePutThere() throws {
        try file("Applications/Foo.app/Contents/Info.plist")
        try file("Applications/Foo.app/Contents/Updated")
        try file("Library/Application Support/Bar/a")
        try file("Library/Application Support/Bar/b")
        try file("Library/Application Support/Baz/a")
        try file("Library/Application Support/Baz/user.txt")
        try file("Library/LaunchDaemons/com.bar.plist")
        try file("usr/local/bin/bar")
        try file("usr/local/share/man/man1/bar.1")
        try file("usr/bin/bar")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("private/etc"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("etc"), withDestinationURL: root.appendingPathComponent("private/etc"))

        let app = PackageFinder.owned(["./", "Foo.app", "Foo.app/Contents", "Foo.app/Contents/Info.plist", "._Foo.app"], prefix: "Applications", root: root)
        XCTAssertEqual(relative(app), ["Applications/Foo.app"])

        let listed = [
            ".", "./Library", "./Library/Application Support",
            "./Library/Application Support/Bar", "./Library/Application Support/Bar/a", "./Library/Application Support/Bar/b",
            "./Library/Application Support/Baz", "./Library/Application Support/Baz/a",
            "./Library/Application Support/Gone", "./Library/LaunchDaemons", "./Library/LaunchDaemons/com.bar.plist",
            "./usr", "./usr/local", "./usr/local/bin", "./usr/local/bin/bar",
            "./usr/local/share", "./usr/local/share/man", "./usr/local/share/man/man1", "./usr/local/share/man/man1/bar.1",
            "./usr/bin", "./usr/bin/bar", "./etc",
        ]
        XCTAssertEqual(relative(PackageFinder.owned(listed, prefix: "/", root: root)), [
            "Library/Application Support/Bar",
            "Library/Application Support/Baz/a",
            "Library/LaunchDaemons/com.bar.plist",
            "usr/local/bin/bar",
            "usr/local/share/man/man1/bar.1",
        ])
    }

    func testReadsReceiptsLeavingOutApple() throws {
        try receipt("com.apple.pkg.Xcode", prefix: "/")
        try receipt("net.example.tool", prefix: "Applications", version: "2.5")
        let found = PackageFinder.receipts(in: receipts)
        XCTAssertEqual(found.map(\.package.id), ["net.example.tool"])
        XCTAssertEqual(found.first?.package.version, "2.5")
        XCTAssertEqual(found.first?.prefix, "Applications")
        XCTAssertNotNil(found.first?.package.date)
    }

    /// Only a receipt with nothing else left starts ticked; a receipt moves with its .bom, and
    /// everything comes back with Put Back.
    func testMovesPackageFilesAndReceiptsAndPutsThemBack() async throws {
        try file("Applications/Foo.app/Contents/Info.plist")
        try receipt("net.example.foo", prefix: "Applications")
        try receipt("net.example.gone", prefix: "/")
        let commands = FakeCommands()
        commands.set(.pkgutil, ["--files", "net.example.foo"], "Foo.app\nFoo.app/Contents\nFoo.app/Contents/Info.plist\n")
        commands.set(.pkgutil, ["--files", "net.example.gone"], "usr\nusr/local\nusr/local/bin\nusr/local/bin/gone\n")

        let admin = FakeAdminRunner()
        let trash = FakeTrash(folder: folder.appendingPathComponent("Trash"))
        let services = AppsServices(trash: trash, admin: admin, running: FakeRunningApps(), log: RemovalLog(url: nil), hasFullDiskAccess: false, isDryRun: false)
        let apps = AppsModel(services: services, roots: [], locations: [], defaults: defaults)
        let model = PackagesModel(apps: apps, receipts: receipts, root: root, runner: commands)

        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.packages.map(\.id), ["net.example.foo", "net.example.gone"])
        XCTAssertEqual(model.packages.map { $0.files.map(\.url.lastPathComponent) }, [["Foo.app", "net.example.foo.plist"], ["net.example.gone.plist"]])
        XCTAssertEqual(model.chosen.map(\.lastPathComponent), ["net.example.gone.plist"], "Only the stale receipt starts ticked")
        XCTAssertNotNil(model.totalSize)
        let stale = try XCTUnwrap(model.packages.last?.files.first)
        let bom = stale.url.deletingPathExtension().appendingPathExtension("bom")
        XCTAssertEqual(model.size(of: stale), (model.sizes[stale.url] ?? 0) + (model.sizes[bom] ?? -1), "A receipt counts its .bom too")

        model.chosen = Set(model.files.map(\.url))
        XCTAssertTrue(model.choosesApp)
        await model.remove()
        await model.waitForFinding()
        XCTAssertNil(apps.errorMessage)
        XCTAssertTrue(model.packages.isEmpty, "With their receipts gone, macOS has forgotten them")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.folder.path).sorted(), [
            "Foo.app", "net.example.foo.bom", "net.example.foo.plist", "net.example.gone.bom", "net.example.gone.plist",
        ])
        XCTAssertEqual(apps.removals.map(\.appName), ["Installer Packages"])
        XCTAssertTrue(admin.calls.isEmpty)

        await apps.putBack(try XCTUnwrap(apps.removals.first))
        model.find()
        await model.waitForFinding()
        XCTAssertEqual(model.packages.map(\.id), ["net.example.foo", "net.example.gone"], "Back where they were")
    }
}
