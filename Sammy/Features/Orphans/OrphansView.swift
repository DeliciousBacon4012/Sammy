import AppKit
import SwiftUI

/// What deleted apps left behind, one section per app ID. Tick what to move to the Trash;
/// anything Sammy is unsure about starts unticked and says why.
struct OrphansView: View {
    @Bindable var model: OrphansModel
    @State private var showsRemoved = false
    @State private var confirms = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !model.groups.isEmpty { bottomBar }
            }
            .animation(.response, value: model.groups)
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        model.find()
                    } label: {
                        Label("Look Again", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r")
                    .disabled(model.isFinding)
                    .help("Look for orphaned files again (⌘R)")
                    Button {
                        showsRemoved.toggle()
                    } label: {
                        Label("Removed", systemImage: "arrow.uturn.backward.circle")
                    }
                    .help("What Sammy moved to the Trash, to put it back")
                    .popover(isPresented: $showsRemoved, arrowEdge: .bottom) {
                        RemovedList(model: model.apps) { model.find() }
                    }
                }
            }
            .alert("Couldn't Move Everything", isPresented: Binding(get: { model.apps.errorMessage != nil }, set: { if !$0 { model.apps.errorMessage = nil } })) {
                Button("OK") { model.apps.errorMessage = nil }
            } message: {
                Text(model.apps.errorMessage ?? "")
            }
            .task {
                if !model.hasFound { model.find() }
            }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasFound {
            ProgressView("Looking for Orphaned Files…")
        } else if model.groups.isEmpty {
            ContentUnavailableView {
                Label("No Orphaned Files", systemImage: "checkmark.circle")
            } description: {
                Text("Every file named for an app belongs to one that's still installed.")
            } actions: {
                Button("Look Again") { model.find() }
            }
        } else {
            List {
                if !model.apps.hasFullDiskAccess, model.items.contains(where: { $0.kind.isProtected }) {
                    Section {
                        FullDiskAccessNote()
                    }
                }
                ForEach(model.groups) { group in
                    Section {
                        ForEach(group.items) { item in
                            LeftoverRow(
                                item: item,
                                size: model.sizes[item.url],
                                reason: model.apps.unavailableReason(item),
                                isChosen: chosen(item),
                                notesPartialMatch: false
                            )
                        }
                    } header: {
                        GroupHeader(model: model, group: group, isChosen: group.items.filter { model.apps.unavailableReason($0) == nil }.map(chosen))
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private var bottomBar: some View {
        HStack(spacing: Design.spacingM) {
            if model.isFinding || model.apps.isRemoving {
                ProgressView().controlSize(.small)
            }
            Text(summary)
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
            Spacer()
            Button("Move to Trash…", role: .destructive) { confirms = true }
                .buttonStyle(.borderedProminent)
                .disabled(model.chosen.isEmpty || model.isFinding || model.apps.isRemoving)
                .confirmationDialog(title, isPresented: $confirms) {
                    Button("Move to Trash", role: .destructive) {
                        Task { await model.remove() }
                    }
                } message: {
                    Text(message)
                }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func chosen(_ item: Leftover) -> Binding<Bool> {
        Binding(
            get: { model.chosen.contains(item.url) },
            set: { ticked in
                if ticked { model.chosen.insert(item.url) } else { model.chosen.remove(item.url) }
            }
        )
    }

    private var summary: String {
        if model.chosen.isEmpty { return String(localized: "Nothing ticked") }
        let size = model.chosenSize.formatted(.byteCount(style: .file))
        return model.chosenGroupCount == 1
            ? String(localized: "\(model.chosen.count) items from 1 app · \(size)")
            : String(localized: "\(model.chosen.count) items from \(model.chosenGroupCount) apps · \(size)")
    }

    private var subtitle: String {
        guard model.hasFound else { return String(localized: "Looking…") }
        let count = model.groups.count == 1 ? String(localized: "1 app") : String(localized: "\(model.groups.count) apps")
        guard let total = model.totalSize else { return String(localized: "\(count) · Measuring…") }
        return "\(count) · \(total.formatted(.byteCount(style: .file)))"
    }

    private var title: String {
        model.chosen.count == 1
            ? String(localized: "Move 1 orphaned item to the Trash?")
            : String(localized: "Move \(model.chosen.count) orphaned items to the Trash?")
    }

    private var message: String {
        var parts = [String(localized: "\(model.chosenSize.formatted(.byteCount(style: .file))) in all. Put them back from Removed in the toolbar until the Trash is emptied.")]
        if model.items.contains(where: { $0.needsAdmin && model.chosen.contains($0.url) }) {
            parts.append(String(localized: "Items in system folders need an administrator password."))
        }
        return parts.joined(separator: " ")
    }
}

/// A section's title: the app ID, why Sammy is unsure if it is, the size, and a box that ticks
/// the whole group, showing a dash when only some are ticked.
private struct GroupHeader: View {
    let model: OrphansModel
    let group: OrphanGroup
    let isChosen: [Binding<Bool>]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.spacingS) {
            Toggle(sources: isChosen, isOn: \.self) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.appName ?? group.id)
                        .font(.headline)
                    if group.appName != nil {
                        Text("\(group.id) · Removed while Sammy watched")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let doubt {
                        Text(doubt)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .toggleStyle(.checkbox)
            .disabled(isChosen.isEmpty)
            Spacer()
            SizeText(size: model.size(of: group))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, Design.spacingXS)
    }

    private var doubt: String? {
        switch group.doubt {
        case .sameDeveloper(let app): String(localized: "Same developer as \(app), which may still use these")
        case .onlyCaches: String(localized: "Only caches and logs, which command-line tools write too")
        case nil: nil
        }
    }
}

/// macOS guards other apps' containers, so they can't be measured or moved without Full Disk Access.
private struct FullDiskAccessNote: View {
    var body: some View {
        HStack(spacing: Design.spacingM) {
            Label("Containers need Full Disk Access to be measured and moved.", systemImage: "lock.shield")
                .foregroundStyle(.secondary)
            Spacer()
            Button("Allow Full Disk Access…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }
}
