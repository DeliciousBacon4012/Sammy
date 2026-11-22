import SwiftUI

/// Developer Files: what Xcode, the simulators, and package managers keep, one section per
/// tool. What's costly to make again starts unticked and says why.
struct DeveloperFilesView: View {
    @Bindable var model: DeveloperFilesModel
    @State private var showsRemoved = false
    @State private var confirms = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !model.items.isEmpty { bottomBar }
            }
            .animation(.response, value: model.items)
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
                    .help("Look for developer files again (⌘R)")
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
            ProgressView("Looking for Developer Files…")
        } else if model.items.isEmpty {
            ContentUnavailableView {
                Label("No Developer Files", systemImage: "checkmark.circle")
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
                        SectionHeader(model: model, kind: section.kind, isChosen: section.items.map(chosen))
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
            Button("Move to Trash…", role: .destructive) {
                Task {
                    await model.checkXcode()
                    confirms = true
                }
            }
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

/// A tool's title and size, with a box that ticks all its items, showing a dash when only some are ticked.
private struct SectionHeader: View {
    let model: DeveloperFilesModel
    let kind: DeveloperItem.Kind
    let isChosen: [Binding<Bool>]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.spacingS) {
            Toggle(sources: isChosen, isOn: \.self) {
                Text(kind.title)
                    .font(.headline)
            }
            .toggleStyle(.checkbox)
            Spacer()
            SizeText(size: model.size(of: kind))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, Design.spacingXS)
    }
}
