import Foundation
import Synchronization
import XCTest
@testable import Sammy

/// Watching folders: new programs are checked against the rules, new launch jobs are pointed
/// out, and unfinished downloads wait.
@MainActor
final class FolderWatchTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FolderWatchTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("apps"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("agents"), withIntermediateDirectories: true)
        // A suite named by a path keeps its plist in the test folder, not in Preferences.
        defaults = UserDefaults(suiteName: folder.appendingPathComponent("defaults").path)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private static let markerRule = #"""
    rule Marker {
        meta:
            description = "MACOS.MARKER"
        strings:
            $a = "sammy-yara-marker"
        condition:
            $a
    }
    """#

    @discardableResult
    private func write(_ text: String, to name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func writeJob(_ label: String, program: String) throws -> URL {
        let url = folder.appendingPathComponent("agents/\(label).plist")
        let job: NSDictionary = ["Label": label, "ProgramArguments": [program]]
        try job.write(to: url)
        return url
    }

    private func makeModel(watcher: FakeFolderWatcher, notifier: FakeProtectionNotifier, newJobs: (@MainActor () -> Void)? = nil) throws -> FolderWatchModel {
        let rules = try YARARules(sources: [.init(namespace: "test", text: Self.markerRule)])
        let places = FolderWatchModel.Places(checked: [folder.appendingPathComponent("apps")], launch: [folder.appendingPathComponent("agents")])
        return FolderWatchModel(watcher: watcher, notifier: notifier, rules: { rules }, places: { places },
                                afterNewJob: newJobs ?? {}, defaults: defaults)
    }

    func testChecksNewProgramsAndTellsOnce() async throws {
        let watcher = FakeFolderWatcher()
        let notifier = FakeProtectionNotifier()
        let model = try makeModel(watcher: watcher, notifier: notifier)
        model.start()
        XCTAssertEqual(watcher.folders.map(\.lastPathComponent), ["apps", "agents"])

        let bad = try write("#!/bin/sh\necho sammy-yara-marker", to: "apps/bad.sh")
        let app = try write("#!/bin/sh\necho sammy-yara-marker", to: "apps/Bad.app/Contents/MacOS/Bad")
        try write("#!/bin/sh\necho hello", to: "apps/fine.sh")
        // Not a program, so not checked even though it matches.
        try write("notes sammy-yara-marker", to: "apps/notes.txt")
        watcher.fire([bad, folder.appendingPathComponent("apps/Bad.app"), folder.appendingPathComponent("apps/fine.sh"),
                      folder.appendingPathComponent("apps/notes.txt")])
        await model.waitUntilIdle()

        XCTAssertEqual(Set(model.found.map(\.url.lastPathComponent)), ["bad.sh", "Bad"])
        XCTAssertEqual(model.checkedCount, 4)
        XCTAssertTrue(app.path.hasSuffix("Bad.app/Contents/MacOS/Bad"))
        // The same file again isn't told twice.
        watcher.fire([bad])
        await model.waitUntilIdle()
        XCTAssertEqual(model.found.count, 2)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(notifier.malware.withLock { $0.sorted() }, ["Bad.app", "bad.sh"])
        XCTAssertEqual(model.foundNames.sorted(), ["Bad.app", "bad.sh"])

        XCTAssertEqual(model.takeFound().count, 2)
        XCTAssertTrue(model.found.isEmpty)
    }

    func testUnfinishedDownloadsAndHiddenFilesWait() async throws {
        let watcher = FakeFolderWatcher()
        let model = try makeModel(watcher: watcher, notifier: FakeProtectionNotifier())
        model.start()
        let partial = try write("#!/bin/sh\necho sammy-yara-marker", to: "apps/setup.sh.crdownload")
        let hidden = try write("#!/bin/sh\necho sammy-yara-marker", to: "apps/.hidden.sh")
        let safari = folder.appendingPathComponent("apps/setup.dmg.download")
        try FileManager.default.createDirectory(at: safari, withIntermediateDirectories: true)
        watcher.fire([partial, hidden, safari])
        await model.waitUntilIdle()
        XCTAssertEqual(model.checkedCount, 0)
        XCTAssertTrue(model.found.isEmpty)
        XCTAssertFalse(FolderWatchModel.isFinished(partial))
        XCTAssertTrue(FolderWatchModel.isFinished(folder.appendingPathComponent("apps/setup.sh")))
    }

    func testPointsOutNewLaunchJobsAndChecksWhatTheyRun() async throws {
        let program = try write("#!/bin/sh\necho sammy-yara-marker", to: "elsewhere/agent")
        let known = try writeJob("com.example.known", program: "/usr/bin/true")
        let watcher = FakeFolderWatcher()
        let notifier = FakeProtectionNotifier()
        var refreshed = 0
        let model = try makeModel(watcher: watcher, notifier: notifier) { refreshed += 1 }
        model.start()

        // Rewritten by an update: already known, so nothing to say.
        watcher.fire([known])
        let added = try writeJob("com.example.new", program: program.path)
        watcher.fire([added])
        await model.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(notifier.jobs.withLock { $0 }, ["com.example.new runs \(program.path)"])
        XCTAssertEqual(refreshed, 1)
        XCTAssertEqual(model.found.map(\.url.lastPathComponent), ["agent"])

        // Removed and added again counts as new.
        try FileManager.default.removeItem(at: added)
        watcher.fire([added])
        _ = try writeJob("com.example.new", program: program.path)
        watcher.fire([added])
        await model.waitUntilIdle()
        XCTAssertEqual(refreshed, 2)

        // Off: no alert, but Suspicious Items still hears about it.
        model.alertsNewJobs = false
        watcher.fire([try writeJob("com.example.quiet", program: "/usr/bin/true")])
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(notifier.jobs.withLock { $0.count }, 2)
        XCTAssertEqual(refreshed, 3)
        await model.waitUntilIdle()
    }

    func testTurningOffStopsWatchingAndIsKept() throws {
        let watcher = FakeFolderWatcher()
        let model = try makeModel(watcher: watcher, notifier: FakeProtectionNotifier())
        XCTAssertTrue(model.isOn)
        model.start()
        XCTAssertTrue(watcher.isRunning)
        model.isOn = false
        XCTAssertFalse(watcher.isRunning)
        XCTAssertTrue(model.watched.checked.isEmpty)
        let again = try makeModel(watcher: FakeFolderWatcher(), notifier: FakeProtectionNotifier())
        XCTAssertFalse(again.isOn)
        model.isOn = true
        XCTAssertTrue(watcher.isRunning)
    }

    /// FSEvents names the item right inside the watched folder, however it spells the path.
    func testRealWatcherReportsTheTopItem() async throws {
        let apps = folder.appendingPathComponent("apps")
        let watcher = FolderWatcher(quietPeriod: .milliseconds(300))
        let seen = expectation(description: "reported")
        var reported: Set<URL> = []
        watcher.start([apps]) { items in
            reported.formUnion(items)
            if reported.contains(where: { $0.lastPathComponent == "New.app" }) { seen.fulfill() }
        }
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(300))
        try write("#!/bin/sh", to: "apps/New.app/Contents/MacOS/New")
        await fulfillment(of: [seen], timeout: 10)
        XCTAssertTrue(reported.contains(apps.appendingPathComponent("New.app")))

        let roots = [(spellings: ["/Applications"], folder: URL(fileURLWithPath: "/Applications"))]
        XCTAssertEqual(FolderWatcher.item(at: "/Applications/Foo.app/Contents/Info.plist", in: roots)?.path, "/Applications/Foo.app")
        XCTAssertNil(FolderWatcher.item(at: "/Applications", in: roots))
        XCTAssertNil(FolderWatcher.item(at: "/ApplicationsOther/x", in: roots))
    }
}

final class FakeFolderWatcher: FolderWatching {
    private(set) var folders: [URL] = []
    private(set) var isRunning = false
    private var onChange: (@MainActor (Set<URL>) -> Void)?

    func start(_ folders: [URL], onChange: @escaping @MainActor (Set<URL>) -> Void) {
        self.folders = folders
        self.onChange = onChange
        isRunning = true
    }

    func stop() {
        isRunning = false
        onChange = nil
    }

    func fire(_ items: [URL]) {
        onChange?(Set(items))
    }
}

final class FakeProtectionNotifier: ProtectionNotifying {
    let malware = Mutex<[String]>([])
    let jobs = Mutex<[String]>([])

    func malwareFound(in name: String, rule: String) async {
        malware.withLock { $0.append(name) }
    }

    func newLaunchJob(_ label: String, program: String) async {
        jobs.withLock { $0.append("\(label) runs \(program)") }
    }
}
