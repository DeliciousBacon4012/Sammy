import AppKit
import SwiftUI

/// What deleted apps left behind, one section per app ID. Tick what to move to the Trash;
/// anything Sammy is unsure about starts unticked and says why.
struct OrphansView: View {
    @Bindable var model: OrphansModel

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if !model.groups.isEmpty {
                    CleanUpBar(
                        summary: summary,
                        isBusy: model.isFinding || model.apps.isRemoving,
                        canMove: !model.chosen.isEmpty,
                        title: title,
                        message: message
                    ) {
                        await model.remove()
                    }
                }
            }
            .animation(.response, value: model.groups)
            .navigationSubtitle(subtitle)
            .cleanUpToolbar(apps: model.apps, isFinding: model.isFinding, help: "Look for orphaned files again (⌘R)") { model.find() }
            .task {
                if !model.hasFound, !model.isFinding { model.find() }
            }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasFound {
            ProgressView("Looking for Orphaned Files…")
        } else if model.groups.isEmpty {
            ContentUnavailableView {
                Label("No Orphaned Files", systemImage: "checkmark.circle")
                    .bounceOnAppear()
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
                        CleanUpHeader(
                            title: group.appName ?? group.id,
                            notes: notes(for: group),
                            size: model.size(of: group),
                            isChosen: group.items.filter { model.apps.unavailableReason($0) == nil }.map(chosen)
                        )
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func chosen(_ item: Leftover) -> Binding<Bool> {
        Binding(
            get: { model.chosen.contains(item.url) },
            set: { ticked in
                if ticked { model.chosen.insert(item.url) } else { model.chosen.remove(item.url) }
            }
        )
    }

    /// Under a group's title: that Sammy saw the app go, and why Sammy is unsure, if it is.
    private func notes(for group: OrphanGroup) -> [String] {
        var notes: [String] = []
        if group.appName != nil { notes.append(String(localized: "\(group.id) · Removed while Sammy watched")) }
        switch group.doubt {
        case .sameDeveloper(let app): notes.append(String(localized: "Same developer as \(app), which may still use these"))
        case .onlyCaches: notes.append(String(localized: "Only caches and logs, which command-line tools write too"))
        case nil: break
        }
        return notes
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
