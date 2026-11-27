import AppKit
import SwiftUI

/// Clean Up › Device Backups: each iPhone and iPad backup Finder made on this Mac, newest first,
/// with older backups of the same device marked, to move the ones picked to the Trash.
struct DeviceBackupsView: View {
    @Bindable var model: DeviceBackupsModel
    @State private var trashing: DeviceBackup?
    @Namespace private var glass

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.backups?.isEmpty == false || model.isReading { bar }
            }
            .animation(.response, value: model.backups)
            .navigationSubtitle(model.backups?.isEmpty == false ? model.size.formatted(.byteCount(style: .file)) : "")
            .task { if model.backups == nil { model.read() } }
            .confirmationDialog(
                trashing.map { String(localized: "Move the backup of \($0.deviceName) to the Trash?") } ?? "",
                isPresented: Binding(get: { trashing != nil }, set: { if !$0 { trashing = nil } }),
                presenting: trashing
            ) { backup in
                Button("Move to Trash") { model.moveToTrash(backup) }
            } message: { backup in
                Text("It frees \(backup.size.formatted(.byteCount(style: .file))) once the Trash is emptied. The device can't be restored from this backup after that.")
            }
            .alert("Couldn't Move the Backup", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
    }

    @ViewBuilder
    private var content: some View {
        if let backups = model.backups, !backups.isEmpty {
            let older = model.older
            List {
                Section {
                    ForEach(backups) { backup in
                        BackupRow(backup: backup, isOlder: older.contains(backup.url))
                            .contextMenu {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([backup.url]) }
                                Divider()
                                Button("Move to Trash…") { trashing = backup }
                            }
                    }
                } footer: {
                    Text("Finder makes these when a device is backed up to this Mac. \"Older\" marks a backup of a device that has a newer one here.")
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.inset)
        } else if model.isReading {
            ProgressView("Reading Backups…")
        } else if model.needsAccess {
            ContentUnavailableView {
                Label("Sammy Can't See Backups", systemImage: "lock")
            } description: {
                Text("macOS keeps device backups private. Give Sammy Full Disk Access in System Settings to list them.")
            } actions: {
                Button("Open Privacy & Security") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
                }
                Button("Read Again") { model.read() }
            }
        } else {
            ContentUnavailableView {
                Label("No Device Backups", systemImage: "iphone")
            } description: {
                Text("No iPhone or iPad has been backed up to this Mac. Backups to iCloud aren't kept here.")
            } actions: {
                Button("Read Again") { model.read() }
            }
        }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: model.isReading)
                    .glassEffectID("summary", in: glass)
                Spacer(minLength: Design.spacingS)
                Button("Read Again") { model.read() }
                    .buttonStyle(.glass)
                    .disabled(model.isReading)
                    .glassEffectID("action", in: glass)
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    private var summary: String {
        guard let backups = model.backups, !model.isReading else { return String(localized: "Reading backups…") }
        let count = backups.count == 1 ? String(localized: "1 backup") : String(localized: "\(backups.count) backups")
        return count + " · " + model.size.formatted(.byteCount(style: .file))
    }
}

/// One backup: the device, its system, when it was made, and its size.
private struct BackupRow: View {
    let backup: DeviceBackup
    let isOlder: Bool

    var body: some View {
        HStack(spacing: Design.spacingS) {
            Image(systemName: backup.symbol)
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(backup.deviceName)
                    .lineLimit(1)
                Text([backup.kind, backup.system].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Design.spacingS)
            if backup.isEncrypted {
                capsule("Encrypted", help: "Its passwords and health data are kept, locked with the backup's password.")
            }
            if isOlder {
                capsule("Older", help: "This device has a newer backup on this Mac.")
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text(backup.size.formatted(.byteCount(style: .file)))
                    .monospacedDigit()
                if let date = backup.date {
                    Text(date, format: .dateTime.year().month().day())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 80, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func capsule(_ text: LocalizedStringKey, help: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(.quaternary, in: .capsule)
            .help(help)
    }
}
