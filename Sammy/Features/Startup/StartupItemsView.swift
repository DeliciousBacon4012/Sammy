import AppKit
import SwiftUI

/// Privacy › Startup Items: what opens at login or runs in the background, by kind, with who
/// signed each one. Unsigned items are marked, since nothing vouches for them. Agents and
/// daemons set up by a plist have a switch; turning one off asks first.
struct StartupItemsView: View {
    @Bindable var model: StartupItemsModel
    @State private var turningOff: StartupItem?
    @Namespace private var glass

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.hasRead, !model.failed { bar }
            }
            .animation(.response, value: model.items)
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await model.read() }
                    } label: {
                        Label("Read Again", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r")
                    .disabled(model.isReading)
                    .help("Read the list again (⌘R)")
                }
            }
            .startOnce(unless: model.hasRead) { await model.read() }
            .confirmationDialog(
                turningOff.map { String(localized: "Turn Off \($0.displayName)?") } ?? "",
                isPresented: Binding(get: { turningOff != nil }, set: { if !$0 { turningOff = nil } }),
                presenting: turningOff
            ) { item in
                Button("Turn Off") { Task { await model.set(item, on: false) } }
            } message: { item in
                Text(Self.turnOffMessage(item))
            }
            .alert("Couldn't Change It", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
    }

    static func turnOffMessage(_ item: StartupItem) -> String {
        var parts = [String(localized: "It stops now and won't start again until you turn it back on here.")]
        if let app = item.parentName, app != item.developer {
            parts.append(String(localized: "\(app) may not work as before."))
        }
        if item.kind == .daemon { parts.append(String(localized: "This needs an administrator password.")) }
        return parts.joined(separator: " ")
    }

    static func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasRead {
            ProgressView("Reading Startup Items…")
        } else if model.failed {
            ContentUnavailableView {
                Label("Couldn't Read Startup Items", systemImage: "exclamationmark.triangle")
            } description: {
                Text("macOS didn't give Sammy its list of login and background items.")
            } actions: {
                Button("Try Again") { Task { await model.read() } }
            }
        } else if model.items.isEmpty {
            ContentUnavailableView {
                Label("Nothing Starts on Its Own", systemImage: "checkmark.circle")
            } description: {
                Text("No app opens at login or runs in the background.")
            }
        } else {
            List {
                ForEach(model.sections, id: \.kind) { section in
                    Section {
                        ForEach(section.items) { item in
                            StartupItemRow(item: item, isChanging: model.changing.contains(item.id)) { on in
                                if on { Task { await model.set(item, on: true) } } else { turningOff = item }
                            }
                        }
                    } header: {
                        Text(Self.title(section.kind))
                    } footer: {
                        Text(Self.note(section.kind))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: model.isReading)
                    .glassEffectID("summary", in: glass)
                Spacer(minLength: Design.spacingS)
                Button("Open Login Items Settings", action: Self.openLoginItemsSettings)
                .buttonStyle(.glass)
                .help("Where macOS switches login and background items on and off")
                .glassEffectID("settings", in: glass)
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    static func title(_ kind: StartupItem.Kind) -> String {
        switch kind {
        case .loginItem: String(localized: "Open at Login")
        case .agent: String(localized: "Background Agents")
        case .daemon: String(localized: "Background Daemons")
        }
    }

    private static func note(_ kind: StartupItem.Kind) -> String {
        switch kind {
        case .loginItem: String(localized: "Open when you log in. Switch these in Login Items settings.")
        case .agent: String(localized: "Run for you while you're logged in. Turning one off stops it now and keeps it from starting again.")
        case .daemon: String(localized: "Run for the whole Mac as root, even before anyone logs in. Turning one off needs an administrator password.")
        }
    }

    private var summary: String {
        if model.isReading { return String(localized: "Reading…") }
        let count = model.items.count == 1 ? String(localized: "1 item") : String(localized: "\(model.items.count) items")
        let unsigned = model.unsigned.count
        guard unsigned > 0 else { return count }
        return count + " · " + (unsigned == 1 ? String(localized: "1 not signed") : String(localized: "\(unsigned) not signed"))
    }

    private var subtitle: String {
        guard model.hasRead else { return String(localized: "Reading…") }
        let off = model.items.filter(\.isOff).count
        let count = model.items.count == 1 ? String(localized: "1 item") : String(localized: "\(model.items.count) items")
        return off == 0 ? count : count + " · " + String(localized: "\(off) off")
    }
}

/// One startup item: its app's icon, its name, who signed it and what it comes with, and a
/// switch, or whether it's off when only Login Items settings can switch it.
struct StartupItemRow: View {
    let item: StartupItem
    var isChanging = false
    /// Called with the switch's new position.
    var onSwitch: @MainActor @Sendable (Bool) -> Void = { _ in }

    var body: some View {
        HStack(spacing: Design.spacingS) {
            icon
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.displayName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Design.spacingXS)
            if !item.isSigned {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("Not signed by a known developer")
                    .accessibilityLabel("Not signed by a known developer")
            }
            if item.canSwitch {
                if isChanging {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Toggle(isOn: Binding(get: { !item.isOff }, set: onSwitch)) {
                        Text(item.displayName)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .help(item.isOff ? "Turn on" : "Turn off")
                }
            } else if item.isOff {
                Text("Off")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: .capsule)
                    .help("Switched off in Login Items settings")
            }
        }
        .help(path ?? item.identifier)
        .contextMenu {
            if let file = item.url ?? item.executablePath.map(URL.init(fileURLWithPath:)) {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                }
            }
            if let program = item.executablePath, program != item.url?.path {
                Button("Show Program in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: program)])
                }
            }
            if let path {
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                }
            }
            Divider()
            Button("Open Login Items Settings", action: StartupItemsView.openLoginItemsSettings)
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let app = item.appURL, FileManager.default.fileExists(atPath: app.path) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
        } else {
            Image(systemName: item.kind == .loginItem ? "app.dashed" : "gearshape.2")
                .foregroundStyle(.secondary)
        }
    }

    private var path: String? {
        (item.url?.path ?? item.executablePath)?.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    /// Who signed it, the app it comes with, and when it appeared.
    private var caption: String {
        let signer = item.developer ?? (item.isApple ? String(localized: "Apple") : item.teamID.map { String(localized: "Team \($0)") })
        var parts = [signer ?? String(localized: "Not signed")]
        if let parent = item.parentName, parent != item.displayName, parent != item.developer {
            parts.append(String(localized: "Comes with \(parent)"))
        }
        if let appeared = item.appeared {
            parts.append(String(localized: "Added \(appeared.formatted(date: .abbreviated, time: .omitted))"))
        }
        return parts.joined(separator: " · ")
    }
}
