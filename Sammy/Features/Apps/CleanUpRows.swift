import AppKit
import SwiftUI

/// One file in Clean Up, with a box to tick it for the Trash.
struct LeftoverRow: View {
    let item: Leftover
    let size: Int64?
    let reason: String?
    @Binding var isChosen: Bool
    /// Orphaned Files explains its doubts per group instead.
    var notesPartialMatch = true
    /// Shown instead of the file name, for folders better known by what they hold.
    var title: String?
    /// Shown instead of the kind of folder.
    var detail: String?
    /// Why it starts unticked, for an item that can still be ticked. (`reason` says why it can't.)
    var note: String?

    var body: some View {
        Toggle(isOn: $isChosen) {
            HStack(spacing: Design.spacingS) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                    .resizable()
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title ?? item.url.lastPathComponent)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(detail == nil ? 1 : 2)
                }
                Spacer(minLength: Design.spacingXS)
                if item.needsAdmin {
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Needs an administrator password")
                        .accessibilityLabel("Needs an administrator password")
                }
                if reason == nil {
                    SizeText(size: size)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .toggleStyle(.checkbox)
        .disabled(reason != nil)
        .help(item.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }
    }

    private var caption: String {
        if let detail { return [note, detail].compactMap(\.self).joined(separator: " · ") }
        // System folders say so, beside the same kinds in the user's Library.
        var parts = [item.url.path.hasPrefix("/Library/") ? String(localized: "System \(item.kind.title)") : item.kind.title]
        if item.isPartial, notesPartialMatch { parts.append(String(localized: "Partial match")) }
        if let reason { parts.append(reason) }
        if let note { parts.append(note) }
        return parts.joined(separator: " · ")
    }
}

/// Every Move to Trash, newest first, with Put Back.
struct RemovedList: View {
    let model: AppsModel
    /// Runs after something comes back, so the screen showing it can look again.
    var afterPutBack: () -> Void = {}
    @State private var erasing: Removal?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Removed")
                .font(.headline)
                .padding([.horizontal, .top], Design.spacingL)
                .padding(.bottom, Design.spacingS)
            if model.removals.isEmpty {
                Text("Apps and files Sammy moves to the Trash show here, so you can put them back.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding([.horizontal, .bottom], Design.spacingL)
            } else {
                List(model.removals.reversed()) { removal in
                    HStack(spacing: Design.spacingM) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(removal.appName)
                            Text(removal.items.count == 1 ? "1 item · \(removal.date.formatted(.relative(presentation: .named)))" : "\(removal.items.count) items · \(removal.date.formatted(.relative(presentation: .named)))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Put Back") {
                            Task {
                                await model.putBack(removal)
                                afterPutBack()
                            }
                        }
                            .disabled(model.isRemoving)
                            .buttonStyle(.glass)
                        Button("Erase…", role: .destructive) { erasing = removal }
                            .disabled(model.isRemoving)
                            .help("Delete these from the Trash now, for good")
                            .buttonStyle(.glass)
                    }
                    .accessibilityElement(children: .combine)
                }
                .frame(minHeight: 120, maxHeight: 320)
            }
        }
        .frame(width: 400)
        .confirmationDialog(erasing.map { String(localized: "Erase \($0.appName) now?") } ?? "", isPresented: Binding(get: { erasing != nil }, set: { if !$0 { erasing = nil } }), presenting: erasing) { removal in
            Button("Erase Now", role: .destructive) {
                Task { await model.erase(removal) }
            }
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.cancelAction)
        } message: { removal in
            Text("What was moved is deleted from the Trash at once and can't be put back. A Mac's SSD can't overwrite deleted files for good the way old hard disks could; FileVault, which encrypts the whole disk, is what keeps them unreadable.")
        }
        .capsuleControls()
    }
}

/// A size, or a quiet placeholder while it's measured.
struct SizeText: View {
    let size: Int64?

    var body: some View {
        if let size {
            Text(size.formatted(.byteCount(style: .file)))
                .rollingNumber(size)
        } else {
            Text("Measuring…")
        }
    }
}

/// A Clean Up section's title, notes under it, its size, and a box that ticks the whole
/// section, showing a dash when only some are ticked.
struct CleanUpHeader: View {
    let title: String
    var notes: [String] = []
    let size: Int64?
    let isChosen: [Binding<Bool>]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.spacingS) {
            Toggle(sources: isChosen, isOn: \.self) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.headline)
                    ForEach(notes, id: \.self) { note in
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .toggleStyle(.checkbox)
            .disabled(isChosen.isEmpty)
            Spacer()
            SizeText(size: size)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, Design.spacingXS)
    }
}

/// What a floating action bar is showing, in a glass capsule like Billy's size readout.
struct GlassSummary: View {
    let text: String
    var isBusy = false
    var systemImage: String?

    var body: some View {
        HStack(spacing: Design.spacingS) {
            if isBusy {
                ProgressView().controlSize(.small)
            } else if let systemImage {
                Image(systemName: systemImage)
                    .contentTransition(.symbolEffect(.replace))
            }
            Text(text)
                .rollingNumber(text)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: .capsule)
    }
}

/// The bar floating over a Clean Up list, on Liquid Glass: what's ticked, and Move to Trash,
/// which asks first.
struct CleanUpBar: View {
    let summary: String
    let isBusy: Bool
    let canMove: Bool
    let title: String
    let message: String
    /// Runs before asking, to check anything the message mentions.
    var prepare: () async -> Void = {}
    let move: () async -> Void
    @State private var confirms = false

    var body: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: isBusy)
                Spacer(minLength: Design.spacingS)
                Button("Move to Trash…", role: .destructive) {
                    Task {
                        await prepare()
                        confirms = true
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(.red)
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!canMove || isBusy)
                .confirmationDialog(title, isPresented: $confirms) {
                    Button("Move to Trash", role: .destructive) {
                        Task { await move() }
                    }
                } message: {
                    Text(message)
                }
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }
}

extension View {
    /// Look Again and Removed in the toolbar, and the alert when a move fails, as every Clean Up list has.
    func cleanUpToolbar(apps: AppsModel, isFinding: Bool, help: LocalizedStringKey, find: @escaping () -> Void) -> some View {
        modifier(CleanUpToolbar(apps: apps, isFinding: isFinding, help: help, find: find))
    }
}

private struct CleanUpToolbar: ViewModifier {
    let apps: AppsModel
    let isFinding: Bool
    let help: LocalizedStringKey
    let find: () -> Void
    @State private var showsRemoved = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        find()
                    } label: {
                        Label("Look Again", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r")
                    .disabled(isFinding)
                    .help(help)
                    Button {
                        showsRemoved.toggle()
                    } label: {
                        Label("Removed", systemImage: "arrow.uturn.backward.circle")
                    }
                    .help("What Sammy moved to the Trash, to put it back")
                    .popover(isPresented: $showsRemoved, arrowEdge: .bottom) {
                        RemovedList(model: apps, afterPutBack: find)
                    }
                }
            }
            .alert("Couldn't Move Everything", isPresented: Binding(get: { apps.errorMessage != nil }, set: { if !$0 { apps.errorMessage = nil } })) {
                Button("OK") { apps.errorMessage = nil }
            } message: {
                Text(apps.errorMessage ?? "")
            }
    }
}

/// What a Clean Up page leaves out without Full Disk Access: reading those places would make
/// macOS ask, one folder at a time, or fail.
struct FullDiskAccessNote: View {
    let text: LocalizedStringKey

    var body: some View {
        HStack(spacing: Design.spacingM) {
            Label(text, systemImage: "lock.shield")
                .foregroundStyle(.secondary)
            Spacer()
            Button("Allow Full Disk Access…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            }
                .buttonStyle(.glass)
        }
    }
}
