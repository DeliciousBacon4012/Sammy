import AppKit
import SwiftUI

/// Privacy › Camera & Microphone: whether each is on now and who's using the microphone, the
/// alert switches, and what happened since Sammy opened.
struct MediaAlertsView: View {
    @Bindable var model: MediaAlertsModel
    @Namespace private var glass

    var body: some View {
        Form {
            Section("Now") {
                LabeledContent("Camera") {
                    status(model.state.cameraOn, detail: nil)
                }
                LabeledContent("Microphone") {
                    status(model.state.microphoneOn, detail: model.state.microphoneApps.formatted(.list(type: .and)))
                }
            }
            Section {
                Toggle("Alert When the Camera Turns On", isOn: $model.alertsCamera)
                Toggle("Alert When the Microphone Turns On", isOn: $model.alertsMicrophone)
            } header: {
                Text("Alerts")
            } footer: {
                HStack(alignment: .firstTextBaseline, spacing: Design.spacingM) {
                    Text("Sammy checks every two seconds while it's open or in the menu bar. For the microphone it names the app; macOS doesn't say which app has the camera. Siri and Dictation listening aren't counted.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Notifications…") {
                        if let url = SettingsPane.notifications.url { NSWorkspace.shared.open(url) }
                    }
                    .help("Where macOS lets Sammy show alerts")
                        .buttonStyle(.glass)
                }
            }
            Section("Since Sammy Opened") {
                if model.events.isEmpty {
                    Text("Nothing turned on or off yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.events) { event in
                        LabeledContent {
                            Text(event.date.formatted(date: .omitted, time: .standard))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        } label: {
                            Label(Self.describe(event), systemImage: icon(event))
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .safeAreaBar(edge: .bottom, spacing: 0) { bar }
        .navigationSubtitle(summary)
    }

    private func status(_ on: Bool, detail: String?) -> some View {
        HStack(spacing: Design.spacingS) {
            if on, let detail, !detail.isEmpty {
                Text(detail)
                    .foregroundStyle(.secondary)
            }
            Badge(title: on ? String(localized: "On") : String(localized: "Off"), color: on ? .orange : .secondary)
        }
    }

    private func icon(_ event: MediaEvent) -> String {
        switch event.device {
        case .camera: event.isOn ? "video.fill" : "video.slash"
        case .microphone: event.isOn ? "mic.fill" : "mic.slash"
        }
    }

    static func describe(_ event: MediaEvent) -> String {
        let apps = event.apps.formatted(.list(type: .and))
        return switch (event.device, event.isOn) {
        case (.camera, true): String(localized: "Camera turned on")
        case (.camera, false): String(localized: "Camera turned off")
        case (.microphone, true): String(localized: "\(apps) started using the microphone")
        case (.microphone, false): String(localized: "\(apps) stopped using the microphone")
        }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: !model.hasRead)
                    .glassEffectID("summary", in: glass)
                Spacer(minLength: Design.spacingS)
                if !model.events.isEmpty {
                    Button("Clear") { model.clearEvents() }
                        .buttonStyle(.glass)
                        .glassEffectID("clear", in: glass)
                }
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    private var summary: String {
        guard model.hasRead else { return String(localized: "Checking…") }
        let camera = model.state.cameraOn ? String(localized: "Camera on") : String(localized: "Camera off")
        let microphone = model.state.microphoneOn ? String(localized: "Microphone on") : String(localized: "Microphone off")
        return camera + " · " + microphone
    }
}
