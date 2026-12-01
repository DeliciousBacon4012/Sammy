import AppKit
import SwiftUI

/// Privacy › App Permissions: each privacy permission, most powerful first, with the apps that
/// were allowed or denied it, and Reset to make an app ask again.
struct PermissionsView: View {
    @Bindable var model: PermissionsModel
    @State private var resetting: PermissionGrant?
    @Namespace private var glass

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.hasRead, !model.needsAccess { bar }
            }
            .animation(.response, value: model.grants)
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
                    .help("Read the permissions again (⌘R)")
                }
            }
            .startOnce(unless: model.hasRead) { await model.read() }
            .confirmationDialog(
                resetting.map { String(localized: "Reset \(Self.title($0.permission)) for \(model.name(of: $0))?") } ?? "",
                isPresented: Binding(get: { resetting != nil }, set: { if !$0 { resetting = nil } }),
                presenting: resetting
            ) { grant in
                Button("Reset") { Task { await model.reset(grant) } }
            } message: { grant in
                Text(resetMessage(grant))
            }
            .alert("Couldn't Reset It", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasRead {
            ProgressView("Reading Permissions…")
        } else if model.needsAccess {
            ContentUnavailableView {
                Label("Sammy Needs Full Disk Access", systemImage: "lock.shield")
            } description: {
                Text("macOS keeps app permissions in a protected place. Allow Sammy in Full Disk Access, then read again.")
            } actions: {
                Button("Allow Full Disk Access…") { open(Permission.fullDiskAccess.settingsURL) }
                Button("Read Again") { Task { await model.read() } }
            }
        } else if model.grants.isEmpty {
            ContentUnavailableView {
                Label("No Permissions Given", systemImage: "checkmark.circle")
            } description: {
                Text("No app has asked for a privacy permission yet.")
            }
        } else {
            List {
                ForEach(model.sections, id: \.permission) { section in
                    Section {
                        ForEach(section.grants) { grant in
                            PermissionRow(grant: grant, model: model) { resetting = grant }
                        }
                    } header: {
                        Text(Self.title(section.permission))
                    } footer: {
                        Text(Self.note(section.permission))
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
                Button("Open Privacy Settings") {
                    open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy"))
                }
                .buttonStyle(.glass)
                .help("Where macOS lists every permission")
                .glassEffectID("settings", in: glass)
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    private func open(_ url: URL?) {
        if let url { NSWorkspace.shared.open(url) }
    }

    private var summary: String {
        if model.isReading { return String(localized: "Reading…") }
        let denied = model.grants.count - model.allowedCount
        return String(localized: "\(model.allowedCount) allowed · \(denied) denied")
    }

    private var subtitle: String {
        guard model.hasRead, !model.needsAccess else { return model.hasRead ? String(localized: "Needs Full Disk Access") : String(localized: "Reading…") }
        return model.appCount == 1 ? String(localized: "1 app") : String(localized: "\(model.appCount) apps")
    }

    private func resetMessage(_ grant: PermissionGrant) -> String {
        var parts = [String(localized: "\(model.name(of: grant)) will have to ask again the next time it needs it.")]
        if grant.client == Bundle.main.bundleIdentifier, grant.permission == .fullDiskAccess {
            parts.append(String(localized: "Sammy can't show this list again until you allow it in Full Disk Access."))
        }
        return parts.joined(separator: " ")
    }

    static func title(_ permission: Permission) -> String {
        switch permission {
        case .fullDiskAccess: String(localized: "Full Disk Access")
        case .accessibility: String(localized: "Accessibility")
        case .screenRecording: String(localized: "Screen & System Audio Recording")
        case .inputMonitoring: String(localized: "Input Monitoring")
        case .camera: String(localized: "Camera")
        case .microphone: String(localized: "Microphone")
        case .automation: String(localized: "Automation")
        case .appManagement: String(localized: "App Management")
        case .developerTools: String(localized: "Developer Tools")
        case .desktopFolder: String(localized: "Desktop Folder")
        case .documentsFolder: String(localized: "Documents Folder")
        case .downloadsFolder: String(localized: "Downloads Folder")
        case .networkVolumes: String(localized: "Network Volumes")
        case .removableVolumes: String(localized: "Removable Volumes")
        case .contacts: String(localized: "Contacts")
        case .calendars: String(localized: "Calendars")
        case .reminders: String(localized: "Reminders")
        case .photos: String(localized: "Photos")
        case .bluetooth: String(localized: "Bluetooth")
        case .speechRecognition: String(localized: "Speech Recognition")
        case .mediaLibrary: String(localized: "Media & Apple Music")
        }
    }

    /// What the permission lets an app do, in plain words.
    static func note(_ permission: Permission) -> String {
        switch permission {
        case .fullDiskAccess: String(localized: "Can read and change every file, including Mail, Messages, Safari, and other apps' data.")
        case .accessibility: String(localized: "Can see what's in every window and control the Mac: click, type, and move windows.")
        case .screenRecording: String(localized: "Can see and record everything on screen, and the sound the Mac plays.")
        case .inputMonitoring: String(localized: "Can see every key you press, even in other apps.")
        case .camera: String(localized: "Can turn on the camera.")
        case .microphone: String(localized: "Can listen through the microphone.")
        case .automation: String(localized: "Can control other apps, like telling Finder to move files.")
        case .appManagement: String(localized: "Can update or delete other apps.")
        case .developerTools: String(localized: "Can run programs that don't meet the Mac's security rules.")
        case .desktopFolder: String(localized: "Can read and change files on the Desktop.")
        case .documentsFolder: String(localized: "Can read and change files in Documents.")
        case .downloadsFolder: String(localized: "Can read and change files in Downloads.")
        case .networkVolumes: String(localized: "Can read and change files on network drives.")
        case .removableVolumes: String(localized: "Can read and change files on USB drives and memory cards.")
        case .contacts: String(localized: "Can read and change your contacts.")
        case .calendars: String(localized: "Can read and change your calendars.")
        case .reminders: String(localized: "Can read and change your reminders.")
        case .photos: String(localized: "Can see your photo library, or only the photos you picked.")
        case .bluetooth: String(localized: "Can find and connect to nearby Bluetooth devices, which can tell where you are.")
        case .speechRecognition: String(localized: "Can turn what you say into text, which may be sent to Apple.")
        case .mediaLibrary: String(localized: "Can see your music and media library.")
        }
    }
}

/// One app's answer: its icon and name, what it may control for Automation, when it changed,
/// whether it's allowed, and Reset.
struct PermissionRow: View {
    let grant: PermissionGrant
    let model: PermissionsModel
    let onReset: () -> Void

    var body: some View {
        HStack(spacing: Design.spacingS) {
            icon
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.name(of: grant))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Design.spacingXS)
            Text(status)
                .font(.caption)
                .foregroundStyle(grant.isAllowed ? .primary : .secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(.quaternary, in: .capsule)
            if model.resetting.contains(grant.id) {
                ProgressView()
                    .controlSize(.small)
            } else if grant.canReset {
                Button("Reset…", action: onReset)
                    .controlSize(.small)
                    .help("Make \(model.name(of: grant)) ask again")
            } else {
                // Keeps the status in line with the rows that have Reset.
                Button("Reset…") {}
                    .controlSize(.small)
                    .hidden()
                    .accessibilityHidden(true)
            }
        }
        .help(grant.client)
        .contextMenu {
            if let app = model.apps[grant.client] {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app]) }
            } else if grant.isPath {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: grant.client)]) }
            }
            Button("Copy \(grant.isPath ? "Path" : "Bundle ID")") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(grant.client, forType: .string)
            }
            Divider()
            Button("Open \(PermissionsView.title(grant.permission)) Settings") {
                if let url = grant.permission.settingsURL { NSWorkspace.shared.open(url) }
            }
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let app = model.apps[grant.client] {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
        } else {
            Image(systemName: grant.isPath ? "terminal" : "app.dashed")
                .foregroundStyle(.secondary)
        }
    }

    private var status: String {
        if grant.isLimited { return String(localized: "Limited") }
        return grant.isAllowed ? String(localized: "Allowed") : String(localized: "Denied")
    }

    /// For Automation, the app it controls; then the bundle ID or where the program is, or that
    /// the app is gone; then when the answer changed.
    private var caption: String {
        var parts: [String] = []
        if let target = model.targetName(of: grant) { parts.append(String(localized: "Controls \(target)")) }
        if grant.isPath {
            parts.append(URL(fileURLWithPath: grant.client).deletingLastPathComponent().path)
        } else if model.apps[grant.client] == nil {
            parts.append(String(localized: "App not found"))
        } else {
            parts.append(grant.client)
        }
        if let changed = grant.changed {
            parts.append(String(localized: "Changed \(changed.formatted(date: .abbreviated, time: .omitted))"))
        }
        return parts.joined(separator: " · ")
    }
}
