import SwiftUI

/// Developer Files: what Xcode, the simulators, and package managers keep, one section per
/// tool. What's costly to make again starts unticked and says why.
struct DeveloperFilesView: View {
    @Bindable var model: DeveloperFilesModel

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if !model.items.isEmpty {
                    CleanUpBar(
                        summary: summary,
                        isBusy: model.isFinding || model.apps.isRemoving,
                        canMove: !model.chosen.isEmpty,
                        title: title,
                        message: message,
                        prepare: { await model.checkXcode() }
                    ) {
                        await model.remove()
                    }
                }
            }
            .animation(.response, value: model.items)
            .navigationSubtitle(subtitle)
            .cleanUpToolbar(apps: model.apps, isFinding: model.isFinding, help: "Look for developer files again (⌘R)") { model.find() }
            .task {
                if !model.hasFound, !model.isFinding { model.find() }
            }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasFound {
            ProgressView("Looking for Developer Files…")
        } else if model.items.isEmpty {
            ContentUnavailableView {
                Label("No Developer Files", systemImage: "checkmark.circle")
                    .bounceOnAppear()
            } description: {
                Text("Xcode, the simulators, and package managers have nothing stored to clear.")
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
                                reason: nil,
                                isChosen: chosen(item),
                                title: item.title,
                                detail: item.detail
                            )
                        }
                    } header: {
                        CleanUpHeader(title: section.kind.title, size: model.size(of: section.kind), isChosen: section.items.map(chosen))
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func chosen(_ item: DeveloperItem) -> Binding<Bool> {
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
            ? String(localized: "1 item · \(size)")
            : String(localized: "\(model.chosen.count) items · \(size)")
    }

    private var subtitle: String {
        guard model.hasFound else { return String(localized: "Looking…") }
        let count = model.items.count == 1 ? String(localized: "1 item") : String(localized: "\(model.items.count) items")
        guard let total = model.totalSize else { return String(localized: "\(count) · Measuring…") }
        return "\(count) · \(total.formatted(.byteCount(style: .file)))"
    }

    private var title: String {
        model.chosen.count == 1
            ? String(localized: "Move 1 developer item to the Trash?")
            : String(localized: "Move \(model.chosen.count) developer items to the Trash?")
    }

    private var message: String {
        var parts = [String(localized: "\(model.chosenSize.formatted(.byteCount(style: .file))) in all. The tools make what they need again. Put them back from Removed in the toolbar until the Trash is emptied.")]
        if model.xcodeIsOpen, model.items.contains(where: { $0.kind != .packages && model.chosen.contains($0.url) }) {
            parts.append(String(localized: "Xcode is open. Quit it first, so no build is using these."))
        }
        return parts.joined(separator: " ")
    }
}
