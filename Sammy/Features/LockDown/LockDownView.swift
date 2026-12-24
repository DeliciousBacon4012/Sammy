import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Privacy › Lock Down: which steps run, the apps to quit, and Lock Down Now.
struct LockDownView: View {
    @Bindable var model: LockDownModel
    @State private var choosing = false
    @Namespace private var glass

    var body: some View {
        Form {
            Section {
                ForEach(LockDownStep.allCases) { step in
                    Toggle(isOn: Binding(
                        get: { model.steps.contains(step) },
                        set: { if $0 { model.steps.insert(step) } else { model.steps.remove(step) } }
                    )) {
                        Text(Self.title(step))
                        Text(Self.detail(step))
                    }
                }
            } header: {
                Text("Steps")
            } footer: {
                Text("They run in this order: the screen locks right away, and apps quit before their disks are ejected. Lock Down is in the menu bar too.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("Keyboard Shortcut", selection: $model.shortcut) {
                    ForEach(GlobalShortcutChoice.allCases) { choice in
                        Text(choice.symbols ?? String(localized: "None")).tag(choice)
                    }
                }
            } footer: {
                Group {
                    if model.shortcutTaken, let symbols = model.shortcut.symbols {
                        Text("Another app already uses \(symbols). Pick another.")
                            .foregroundStyle(.orange)
                    } else {
                        Text("Works in every app while Sammy is open or in the menu bar.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                ForEach(model.apps, id: \.self) { id in
                    LockDownAppRow(bundleID: id) { model.remove(id) }
                }
                HStack {
                    Spacer()
                    Menu("Add App") {
                        ForEach(runningApps, id: \.bundleIdentifier) { app in
                            Button(app.localizedName ?? app.bundleIdentifier ?? "") {
                                if let id = app.bundleIdentifier { model.add(id) }
                            }
                        }
                        if !runningApps.isEmpty { Divider() }
                        Button("Choose…") { choosing = true }
                    }
                    .fixedSize()
                    .help("Pick an app Lock Down quits")
                }
            } header: {
                Text("Apps to Quit")
            } footer: {
                Text(model.apps.isEmpty
                    ? "Add the apps Lock Down should quit, like Messages or Mail."
                    : "Each app is asked to quit as its Quit command does, so one with unsaved work can still ask first.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .safeAreaBar(edge: .bottom, spacing: 0) { bar }
        .navigationSubtitle(model.steps.count == 1 ? String(localized: "1 step") : String(localized: "\(model.steps.count) steps"))
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.application], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls { if let id = Bundle(url: url)?.bundleIdentifier { model.add(id) } }
        }
    }

    /// Apps with a window or a Dock icon, not yet picked, by name.
    private var runningApps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != Bundle.main.bundleIdentifier && !model.apps.contains($0.bundleIdentifier!) }
            .sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: model.isRunning)
                    .glassEffectID("summary", in: glass)
                Spacer(minLength: Design.spacingS)
                Button("Lock Down Now") { Task { await model.lockDown() } }
                    .buttonStyle(.glassProminent)
                    .disabled(model.isRunning || model.steps.isEmpty)
                    .help("Run the checked steps now")
                    .glassEffectID("run", in: glass)
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    private var summary: String {
        if model.isRunning { return String(localized: "Locking down…") }
        guard let last = model.lastRun else { return String(localized: "Not run yet") }
        let when = String(localized: "Ran \(last.formatted(date: .omitted, time: .shortened))")
        guard !model.failed.isEmpty else { return when }
        let names = LockDownStep.allCases.filter(model.failed.contains).map(Self.title).formatted(.list(type: .and))
        return when + " · " + String(localized: "\(names) didn't work")
    }

    static func title(_ step: LockDownStep) -> String {
        switch step {
        case .quitApps: String(localized: "Quit Apps")
        case .ejectDisks: String(localized: "Eject Disks")
        case .clearClipboard: String(localized: "Clear the Clipboard")
        case .turnOffWiFi: String(localized: "Turn Off Wi-Fi")
        case .turnOffBluetooth: String(localized: "Turn Off Bluetooth")
        case .lockScreen: String(localized: "Lock the Screen")
        }
    }

    static func detail(_ step: LockDownStep) -> String {
        switch step {
        case .quitApps: String(localized: "The apps picked below.")
        case .ejectDisks: String(localized: "External drives, memory cards, disk images, and network shares.")
        case .clearClipboard: String(localized: "Whatever is copied now.")
        case .turnOffWiFi: String(localized: "Leaves every network until you turn it back on.")
        case .turnOffBluetooth: String(localized: "Disconnects keyboards, mice, and headphones too. macOS asks once whether Sammy may use Bluetooth.")
        case .lockScreen: String(localized: "Needs your password or Touch ID to get back in.")
        }
    }
}

/// An app Lock Down quits: its icon, name, and a remove button.
private struct LockDownAppRow: View {
    let bundleID: String
    let onRemove: () -> Void

    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        HStack(spacing: Design.spacingS) {
            Group {
                if let url {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
                } else {
                    Image(systemName: "app.dashed").foregroundStyle(.secondary)
                }
            }
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)
            Text(url.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundleID)
            Spacer()
            Button("Remove", systemImage: "minus.circle", action: onRemove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Don't quit this app")
        }
        .help(bundleID)
    }
}
