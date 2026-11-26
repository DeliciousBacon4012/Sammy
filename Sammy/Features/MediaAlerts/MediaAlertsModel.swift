import Foundation
import Observation

/// One time the camera or a microphone turned on or off.
struct MediaEvent: Identifiable, Equatable {
    enum Device: Equatable { case camera, microphone }
    let id = UUID()
    let date: Date
    let device: Device
    let isOn: Bool
    /// For a microphone, the apps that started using it, or that stopped.
    let apps: [String]
}

/// Privacy › Camera & Microphone: watches both every two seconds while Sammy runs, window or
/// not, keeps what happened since Sammy opened, and notifies when either turns on.
@Observable
final class MediaAlertsModel {
    private(set) var state = MediaState()
    private(set) var hasRead = false
    /// Newest first, at most `maxEvents`.
    private(set) var events: [MediaEvent] = []

    var alertsCamera: Bool {
        didSet { defaults.set(alertsCamera, forKey: Keys.camera) }
    }
    var alertsMicrophone: Bool {
        didSet { defaults.set(alertsMicrophone, forKey: Keys.microphone) }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let notifier: any MediaNotifying
    @ObservationIgnored var read: @Sendable () async -> MediaState = { await MediaAlertsModel.readDevices() }
    @ObservationIgnored private var watching: Task<Void, Never>?
    static let maxEvents = 100

    private enum Keys {
        static let camera = "media.alertsCamera"
        static let microphone = "media.alertsMicrophone"
    }

    init(notifier: any MediaNotifying, defaults: UserDefaults = .standard) {
        self.notifier = notifier
        self.defaults = defaults
        alertsCamera = defaults.bool(forKey: Keys.camera)
        alertsMicrophone = defaults.bool(forKey: Keys.microphone)
    }

    @concurrent private static func readDevices() async -> MediaState { MediaDevices.read() }

    /// Checks now and every two seconds while Sammy runs.
    func startWatching() {
        guard watching == nil else { return }
        watching = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.update(to: await self.read(), at: .now)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// Records what changed and notifies for what turned on. The first read only sets the state.
    func update(to new: MediaState, at date: Date) async {
        defer {
            state = new
            hasRead = true
        }
        guard hasRead else { return }
        var happened: [MediaEvent] = []
        if new.cameraOn != state.cameraOn {
            happened.append(MediaEvent(date: date, device: .camera, isOn: new.cameraOn, apps: []))
        }
        let before = Set(state.microphoneApps)
        let started = new.microphoneApps.filter { !before.contains($0) }
        let stopped = state.microphoneApps.filter { !new.microphoneApps.contains($0) }
        if !started.isEmpty { happened.append(MediaEvent(date: date, device: .microphone, isOn: true, apps: started)) }
        if !stopped.isEmpty { happened.append(MediaEvent(date: date, device: .microphone, isOn: false, apps: stopped)) }
        guard !happened.isEmpty else { return }
        events = Array((happened.reversed() + events).prefix(Self.maxEvents))
        for event in happened where event.isOn {
            switch event.device {
            case .camera where alertsCamera:
                await notifier.mediaTurnedOn(title: String(localized: "The Camera Turned On"), body: String(localized: "macOS doesn't say which app is using it. Look for the green dot next to the camera."))
            case .microphone where alertsMicrophone:
                let apps = event.apps.formatted(.list(type: .and))
                await notifier.mediaTurnedOn(title: String(localized: "\(apps) Is Using the Microphone"), body: String(localized: "It started listening just now."))
            default:
                break
            }
        }
    }

    func clearEvents() { events = [] }
}
