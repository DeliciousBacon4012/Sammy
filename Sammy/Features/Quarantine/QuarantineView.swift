import AppKit
import SwiftUI

/// What's in Sammy's quarantine, newest first, each with Put Back and Delete….
struct QuarantineList: View {
    let model: QuarantineModel
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: QuarantinedItem?

    var body: some View {
        VStack(spacing: 0) {
            if model.items.isEmpty {
                ContentUnavailableView {
                    Label("Nothing in Quarantine", systemImage: "archivebox")
                } description: {
                    Text("Programs you quarantine from Malware Scan or Suspicious Items wait here, stopped, until you put them back or delete them.")
                }
            } else {
                List(model.items) { item in
                    QuarantineRow(item: item, isWorking: model.isWorking) {
                        Task { await model.restore(item) }
                    } onDelete: {
                        deleting = item
                    }
                }
                .listStyle(.inset)
            }
            HStack {
                Text(model.items.count == 1 ? String(localized: "1 item") : String(localized: "\(model.items.count) items"))
                    .rollingNumber(model.items.count)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(Design.spacingM)
        }
        .frame(width: 560, height: 420)
        .animation(.response, value: model.items)
        .confirmationDialog(
            deleting.map { String(localized: "Delete \($0.name) for good?") } ?? "",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { item in
            Button("Delete", role: .destructive) { model.delete(item) }
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.cancelAction)
        } message: { item in
            Text(item.jobs.isEmpty
                ? "It's deleted at once and can't be put back."
                : "It and what started it are deleted at once and can't be put back.")
        }
        .alert("Quarantine", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

/// One quarantined item: what it was, where it came from, why, and when.
struct QuarantineRow: View {
    let item: QuarantinedItem
    let isWorking: Bool
    let onRestore: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.spacingS) {
            Image(systemName: item.name.hasSuffix(".app") ? "app.dashed" : "doc")
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.original.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: Design.spacingS)
            Button("Put Back") { onRestore() }
                .buttonStyle(.glass)
                .disabled(isWorking)
                .help("Put it back where it was, with what started it")
            Button("Delete…", role: .destructive) { onDelete() }
                .buttonStyle(.glass)
                .disabled(isWorking)
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        var parts = [item.reason, item.date.formatted(date: .abbreviated, time: .shortened)]
        if !item.jobs.isEmpty {
            parts.append(item.jobs.count == 1 ? String(localized: "1 launch job stopped") : String(localized: "\(item.jobs.count) launch jobs stopped"))
        }
        if item.isDryRun { parts.append(String(localized: "Dry run: nothing moved")) }
        return parts.joined(separator: " · ")
    }
}

/// A toolbar button that opens the quarantine, with how many items are in it.
struct QuarantineToolbarButton: View {
    @Bindable var model: QuarantineModel

    var body: some View {
        Button {
            model.isShowingList = true
        } label: {
            Label("Quarantine", systemImage: "archivebox")
        }
        .badge(model.items.count)
        .help(model.items.isEmpty ? "Quarantine is empty" : "Open the quarantine (\(model.items.count))")
        .sheet(isPresented: $model.isShowingList) { QuarantineList(model: model) }
    }
}

extension View {
    /// Asks before quarantining, saying what will happen.
    func quarantineDialog(_ target: Binding<QuarantineTarget?>, model: QuarantineModel, done: @escaping (QuarantineTarget) -> Void) -> some View {
        confirmationDialog(
            target.wrappedValue.map { String(localized: "Quarantine \($0.item.lastPathComponent)?") } ?? "",
            isPresented: Binding(get: { target.wrappedValue != nil }, set: { if !$0 { target.wrappedValue = nil } }),
            presenting: target.wrappedValue
        ) { chosen in
            Button("Quarantine") {
                Task {
                    if await model.quarantine(chosen.url, reason: chosen.reason) { done(chosen) }
                }
            }
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.cancelAction)
        } message: { _ in
            Text("Sammy quits it, stops anything that starts it, and moves it into its quarantine, where you can put it back or delete it.")
        }
        .alert("Couldn't Quarantine", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

/// What a Quarantine… button asks to quarantine.
struct QuarantineTarget: Identifiable {
    let url: URL
    /// The whole app or file that moves.
    let item: URL
    let reason: String
    /// The finding, so its page can forget it.
    let finding: String
    var id: String { finding }
}
