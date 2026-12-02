import AppKit
import SwiftUI

/// Privacy › Listening Apps: each program waiting for connections, its ports, and who signed it.
struct ListeningAppsView: View {
    @Bindable var model: ListeningAppsModel
    @Namespace private var glass

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.hasRead, !model.failed { bar }
            }
            .animation(.response, value: model.apps)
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
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasRead {
            ProgressView("Reading Listening Apps…")
        } else if model.failed {
            ContentUnavailableView {
                Label("Couldn't Read the List", systemImage: "exclamationmark.triangle")
            } description: {
                Text("macOS didn't say which programs are waiting for connections.")
            } actions: {
                Button("Try Again") { Task { await model.read() } }
            }
        } else if model.apps.isEmpty {
            ContentUnavailableView("Nothing Is Listening", systemImage: "checkmark.circle", description: Text("No program is waiting for connections."))
                .bounceOnAppear()
        } else {
            List {
                if !model.reachable.isEmpty {
                    Section {
                        ForEach(model.reachable) { ListeningAppRow(app: $0) }
                    } header: {
                        Text("Reachable from the Network")
                    } footer: {
                        Text("Other devices on the same network can try to connect to these. The firewall can block them: System Settings › Network › Firewall.")
                            .foregroundStyle(.secondary)
                    }
                }
                if !model.localOnly.isEmpty {
                    Section {
                        ForEach(model.localOnly) { ListeningAppRow(app: $0) }
                    } header: {
                        Text("This Mac Only")
                    } footer: {
                        Text("Only programs on this Mac can connect to these.")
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
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    private var summary: String {
        if model.isReading { return String(localized: "Reading…") }
        let unsigned = model.apps.filter { !$0.signer.isSigned }.count
        let reachable = String(localized: "\(model.reachable.count) reachable from the network")
        return unsigned == 0 ? reachable : reachable + " · " + String(localized: "\(unsigned) not signed")
    }

    private var subtitle: String {
        guard model.hasRead else { return String(localized: "Reading…") }
        return model.apps.count == 1 ? String(localized: "1 program") : String(localized: "\(model.apps.count) programs")
    }
}

/// One program: its icon and name, who signed it, and its ports.
struct ListeningAppRow: View {
    let app: ListeningApp
    @State private var showsWhatItDoes = false

    var body: some View {
        HStack(spacing: Design.spacingS) {
            icon
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                    .lineLimit(1)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Design.spacingXS)
            if !app.signer.isSigned {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("Not signed by a known developer")
                    .accessibilityLabel("Not signed by a known developer")
            }
        }
        .help(app.path)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: appPath)]) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(app.path, forType: .string)
            }
            if appPath.hasSuffix(".app") {
                Divider()
                Button("What It Does…") { showsWhatItDoes = true }
            }
        }
        .sheet(isPresented: $showsWhatItDoes) {
            AppIntelligenceSheet(app: URL(fileURLWithPath: appPath))
        }
    }

    @ViewBuilder
    private var icon: some View {
        if appPath.hasSuffix(".app") {
            Image(nsImage: NSWorkspace.shared.icon(forFile: appPath))
                .resizable()
        } else {
            Image(systemName: "terminal")
                .foregroundStyle(.secondary)
        }
    }

    /// The outermost app bundle, for its icon, or the program itself.
    private var appPath: String {
        guard let range = app.path.range(of: ".app/") else { return app.path }
        return String(app.path[..<range.lowerBound]) + ".app"
    }

    private var caption: String {
        let signer = app.signer.isApple ? String(localized: "Apple")
            : app.signer.developer ?? app.signer.teamID.map { String(localized: "Team \($0)") } ?? String(localized: "Not signed")
        let ports = app.sockets.map { String($0.port) }
        var seen = Set<String>()
        let unique = ports.filter { seen.insert($0).inserted }
        let portText = unique.count == 1 ? String(localized: "Port \(unique[0])") : String(localized: "Ports \(unique.joined(separator: ", "))")
        return signer + " · " + portText
    }
}
