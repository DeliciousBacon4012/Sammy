import AppKit
import SwiftUI

/// Privacy › Wi-Fi Networks: the saved networks in the order the Mac prefers them. Select some
/// and Forget; it asks first, then macOS asks for an administrator password.
struct WiFiNetworksView: View {
    @Bindable var model: WiFiNetworksModel
    @State private var forgetting: Set<String>?
    @Namespace private var glass

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.hasRead, model.device != nil { bar }
            }
            .animation(.response, value: model.networks)
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await model.read() }
                    } label: {
                        Label("Read Again", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r")
                    .disabled(model.isReading || model.isForgetting)
                    .help("Read the saved networks again (⌘R)")
                }
            }
            .startOnce(unless: model.hasRead) { await model.read() }
            .confirmationDialog(
                forgetting.map(title) ?? "",
                isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
                presenting: forgetting
            ) { names in
                Button("Forget", role: .destructive) { Task { await model.forget(names) } }
            } message: { names in
                Text(names.count == 1
                    ? "The Mac won't join it on its own any more, and joining again needs the password. macOS asks for an administrator password."
                    : "The Mac won't join them on its own any more, and joining again needs the password. macOS asks for an administrator password.")
            }
            .alert("Couldn't Forget Every Network", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasRead {
            ProgressView("Reading Wi-Fi Networks…")
        } else if model.device == nil {
            ContentUnavailableView("No Wi-Fi", systemImage: "wifi.slash", description: Text("This Mac has no Wi-Fi."))
        } else if model.networks.isEmpty {
            ContentUnavailableView("No Saved Networks", systemImage: "checkmark.circle", description: Text("This Mac doesn't remember any Wi-Fi network."))
                .bounceOnAppear()
        } else {
            List(selection: $model.selection) {
                Section {
                    ForEach(model.networks, id: \.self) { name in
                        Label(name, systemImage: "wifi")
                            .lineLimit(1)
                    }
                } footer: {
                    Text("The Mac remembers every network it joins, in the order it prefers them, so this list shows places it has been. Select networks to forget them.")
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.inset)
            .onDeleteCommand { if !model.selection.isEmpty { forgetting = model.selection } }
            .onExitCommand { model.selection = [] }
            .contextMenu(forSelectionType: String.self) { names in
                if !names.isEmpty {
                    Button("Forget…") { forgetting = names }
                        .disabled(model.isForgetting)
                }
            }
            .onDeleteCommand { if !model.selection.isEmpty { forgetting = model.selection } }
        }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: model.isReading || model.isForgetting)
                    .glassEffectID("summary", in: glass)
                Spacer(minLength: Design.spacingS)
                Button("Wi-Fi Settings") {
                    if let url = SettingsPane.wifi.url { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(.glass)
                .help("Where macOS lists known networks")
                .glassEffectID("settings", in: glass)
                Button(model.selection.count > 1 ? "Forget \(model.selection.count) Networks…" : "Forget…") {
                    forgetting = model.selection
                }
                .buttonStyle(.glassProminent)
                .disabled(model.selection.isEmpty || model.isForgetting)
                .glassEffectID("forget", in: glass)
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    private func title(_ names: Set<String>) -> String {
        if names.count == 1, let name = names.first { return String(localized: "Forget “\(name)”?") }
        return String(localized: "Forget \(names.count) Networks?")
    }

    private var summary: String {
        if model.isForgetting { return String(localized: "Forgetting…") }
        if model.isReading { return String(localized: "Reading…") }
        return model.selection.isEmpty
            ? String(localized: "Select networks to forget")
            : String(localized: "\(model.selection.count) selected")
    }

    private var subtitle: String {
        guard model.hasRead else { return String(localized: "Reading…") }
        return model.networks.count == 1 ? String(localized: "1 network") : String(localized: "\(model.networks.count) networks")
    }
}
