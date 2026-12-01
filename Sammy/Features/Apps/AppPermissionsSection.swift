import AppKit
import SwiftUI

/// The app inspector's Permissions: what the selected app was allowed or denied, from the same
/// reading as Privacy › App Permissions, with Reset to make it ask again.
struct AppPermissionsSection: View {
    let permissions: PermissionsModel
    let bundleID: String
    let appName: String
    @State private var resetting: PermissionGrant?

    var body: some View {
        VStack(alignment: .leading, spacing: Design.spacingS) {
            HStack {
                Text("Permissions")
                    .font(.headline)
                Spacer()
                if permissions.isReading {
                    ProgressView().controlSize(.small)
                }
            }
            content
        }
        .animation(.response, value: grants)
        .task { if !permissions.hasRead { await permissions.read() } }
        .confirmationDialog(
            resetting.map { String(localized: "Reset \(PermissionsView.title($0.permission)) for \(appName)?") } ?? "",
            isPresented: Binding(get: { resetting != nil }, set: { if !$0 { resetting = nil } }),
            presenting: resetting
        ) { grant in
            Button("Reset") { Task { await permissions.reset(grant) } }
        } message: { _ in
            Text("\(appName) will have to ask again the next time it needs it.")
        }
    }

    private var grants: [PermissionGrant] { permissions.grants(for: bundleID) }

    @ViewBuilder
    private var content: some View {
        if !permissions.hasRead {
            EmptyView()
        } else if permissions.needsAccess {
            Text("macOS keeps app permissions in a protected place. With Full Disk Access, Sammy can show them here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Allow Full Disk Access…") { open(Permission.fullDiskAccess.settingsURL) }
        } else if grants.isEmpty {
            Text("\(appName) hasn't asked for a privacy permission.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: Design.spacingXS) {
                ForEach(grants) { grant in
                    row(grant)
                }
            }
        }
    }

    private func row(_ grant: PermissionGrant) -> some View {
        HStack(spacing: Design.spacingS) {
            VStack(alignment: .leading, spacing: 1) {
                Text(PermissionsView.title(grant.permission))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let target = permissions.targetName(of: grant) {
                    Text("Controls \(target)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Design.spacingXS)
            if permissions.resetting.contains(grant.id) {
                ProgressView().controlSize(.small)
            } else {
                Text(status(grant))
                    .font(.caption)
                    .foregroundStyle(grant.isAllowed ? .primary : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: .capsule)
            }
        }
        .font(.callout)
        .help(PermissionsView.note(grant.permission))
        .accessibilityElement(children: .combine)
        .contextMenu {
            if grant.canReset {
                Button("Reset…") { resetting = grant }
            }
            Button("Open \(PermissionsView.title(grant.permission)) Settings") { open(grant.permission.settingsURL) }
        }
    }

    private func status(_ grant: PermissionGrant) -> String {
        if grant.isLimited { return String(localized: "Limited") }
        return grant.isAllowed ? String(localized: "Allowed") : String(localized: "Denied")
    }

    private func open(_ url: URL?) {
        if let url { NSWorkspace.shared.open(url) }
    }
}
