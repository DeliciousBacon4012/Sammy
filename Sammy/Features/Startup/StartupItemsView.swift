import AppKit
import SwiftUI

/// Privacy › Startup Items: what opens at login or runs in the background, by kind, with who
/// signed each one. Unsigned items are marked, since nothing vouches for them.
struct StartupItemsView: View {
    let model: StartupItemsModel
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
            .task { if !model.hasRead { await model.read() } }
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
                        ForEach(section.items) { StartupItemRow(item: $0) }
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
                Button("Open Login Items Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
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
        case .loginItem: String(localized: "Open when you log in.")
        case .agent: String(localized: "Run for you while you're logged in.")
        case .daemon: String(localized: "Run for the whole Mac as root, even before anyone logs in.")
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

/// One startup item: its app's icon, its name, who signed it and what it comes with, and
/// whether it's off.
struct StartupItemRow: View {
    let item: StartupItem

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
            if item.isOff {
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
