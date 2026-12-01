import XCTest
@testable import Sammy

final class FakeMediaNotifier: MediaNotifying, @unchecked Sendable {
    var posted: [String] = []
    func mediaTurnedOn(title: String, body: String) async { posted.append(title) }
}

@MainActor
final class MediaAlertsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        // A suite named by a file path keeps test defaults out of ~/Library/Preferences.
        suite = FileManager.default.temporaryDirectory.appendingPathComponent("SammyMedia-\(UUID().uuidString)").path
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private let zoom = MicrophoneUser(pid: 10, path: "/Applications/zoom.us.app/Contents/MacOS/zoom.us")
    private let chromeHelper = MicrophoneUser(pid: 11, path: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper")
    private let chrome = MicrophoneUser(pid: 12, path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")

    /// A helper counts as its app, a tool as itself, and Siri's listener isn't counted.
    func testNamesMicrophoneUsers() {
        XCTAssertEqual(zoom.appName, "zoom.us")
        XCTAssertEqual(chromeHelper.appName, "Google Chrome")
        XCTAssertEqual(MicrophoneUser(pid: 1, path: "/opt/homebrew/bin/sox").appName, "sox")
        XCTAssertTrue(MicrophoneUser(pid: 2, path: "/System/Library/PrivateFrameworks/CoreSpeech.framework/corespeechd").isSystemListener)
        XCTAssertFalse(zoom.isSystemListener)
        XCTAssertEqual(MediaState(microphoneUsers: [chromeHelper, chrome, zoom]).microphoneApps, ["Google Chrome", "zoom.us"])
        // Reading this Mac works without any permission.
        _ = MediaDevices.read()
    }

    /// The first read only sets the state; then each change is recorded, newest first, and only
    /// what turned on notifies, only with its alert on.
    func testRecordsAndAlerts() async {
        let notifier = FakeMediaNotifier()
        let model = MediaAlertsModel(notifier: notifier, defaults: defaults)
        await model.update(to: MediaState(cameraOn: true), at: .now)
        XCTAssertTrue(model.events.isEmpty)

        await model.update(to: MediaState(cameraOn: false, microphoneUsers: [zoom]), at: .now)
        XCTAssertEqual(model.events.map(\.device), [.microphone, .camera])
        XCTAssertEqual(model.events[0].apps, ["zoom.us"])
        XCTAssertTrue(notifier.posted.isEmpty)

        model.alertsCamera = true
        model.alertsMicrophone = true
        XCTAssertTrue(defaults.bool(forKey: "media.alertsCamera"))
        await model.update(to: MediaState(cameraOn: true, microphoneUsers: [zoom, chromeHelper]), at: .now)
        XCTAssertEqual(notifier.posted.count, 2)
        XCTAssertTrue(notifier.posted.contains { $0.contains("Google Chrome") && !$0.contains("zoom") })

        await model.update(to: MediaState(cameraOn: false), at: .now)
        XCTAssertEqual(notifier.posted.count, 2)
        XCTAssertEqual(model.events.first?.isOn, false)
        XCTAssertEqual(Set(model.events.first(where: { $0.device == .microphone })?.apps ?? []), ["zoom.us", "Google Chrome"])

        model.clearEvents()
        XCTAssertTrue(model.events.isEmpty)
    }
}
