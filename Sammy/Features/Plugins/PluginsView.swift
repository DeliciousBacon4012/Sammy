import SwiftUI

/// Plug-ins: audio plug-ins, Quick Look previews, screen savers, Safari extensions, and the
/// rest, one section per kind. Nothing starts ticked.
struct PluginsView: View {
    @Bindable var model: PluginsModel

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if !model.movable.isEmpty {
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
            .animation(.response, value: model.items)
            .navigationSubtitle(subtitle)
            .cleanUpToolbar(apps: model.apps, isFinding: model.isFinding, help: "Look for plug-ins again (⌘R)") { model.find() }
            .task {
                if !model.hasFound, !model.isFinding { model.find() }
            }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasFound {
            ProgressView("Looking for Plug-ins…")
        } else if model.items.isEmpty {
            ContentUnavailableView {
                Label("No Plug-ins", systemImage: "checkmark.circle")
                    .bounceOnAppear()
            } description: {
                Text("No app has added audio plug-ins, Quick Look previews, screen savers, Safari extensions, or other plug-ins.")
            } actions: {
                Button("Look Again") { model.find() }
            }
        } else {
            List {
                ForEach(model.sections, id: \.kind) { section in
                    Section {
                        ForEach(section.items) { item in
                            LeftoverRow(
                                item: item.leftover,
                                size: model.sizes[item.url],
                                reason: item.app.map { String(localized: "Comes with \($0)") },
                                isChosen: chosen(item),
                                title: item.name,
                                detail: item.detail
                            )
                        }
                    } header: {
                        CleanUpHeader(
                            title: section.kind.title,
                            size: section.kind == .safari ? nil : model.size(of: section.kind),
                            isChosen: section.items.filter { $0.app == nil }.map(chosen)
                        )
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func chosen(_ item: PluginItem) -> Binding<Bool> {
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
        return model.chosen.count == 1
            ? String(localized: "1 plug-in · \(size)")
            : String(localized: "\(model.chosen.count) plug-ins · \(size)")
    }

    private var subtitle: String {
        guard model.hasFound else { return String(localized: "Looking…") }
        let count = model.items.count == 1 ? String(localized: "1 plug-in") : String(localized: "\(model.items.count) plug-ins")
        guard let total = model.totalSize else { return String(localized: "\(count) · Measuring…") }
        return "\(count) · \(total.formatted(.byteCount(style: .file)))"
    }

    private var title: String {
        model.chosen.count == 1
            ? String(localized: "Move 1 plug-in to the Trash?")
            : String(localized: "Move \(model.chosen.count) plug-ins to the Trash?")
    }

    private var message: String {
        var parts = [String(localized: "Apps that use them may stop working as before. Put them back from Removed in the toolbar until the Trash is emptied.")]
        if model.items.contains(where: { $0.needsAdmin && model.chosen.contains($0.url) }) {
            parts.append(String(localized: "Plug-ins for all users need an administrator password."))
        }
        return parts.joined(separator: " ")
    }
}
