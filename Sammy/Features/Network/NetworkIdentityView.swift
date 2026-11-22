import AppKit
import SwiftUI

/// Network Identity: how the Mac shows itself on a network. Each Wi-Fi and Ethernet port's
/// address, where it comes from, and Randomize and Restore, each asking first.
struct NetworkIdentityView: View {
    @Bindable var model: NetworkIdentityModel
    @State private var asking: Request?

    /// A change waiting for the user to confirm it.
    private struct Request: Identifiable {
        let interface: NetworkInterface
        let restores: Bool
        var id: String { interface.device + (restores ? "-restore" : "-randomize") }
    }

    var body: some View {
        content
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await model.read() }
                    } label: {
                        Label("Read Again", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r")
                    .disabled(model.changing != nil)
                    .help("Read the addresses again (⌘R)")
                }
            }
            .confirmationDialog(
                asking.map { title(for: $0) } ?? "",
                isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                presenting: asking
            ) { request in
                Button(request.restores ? "Restore" : "Randomize") {
                    Task {
                        if request.restores { await model.restore(request.interface) } else { await model.randomize(request.interface) }
                    }
                }
            } message: { request in
                Text(message(for: request))
            }
            .alert("Couldn't Change the Address", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
            .task {
                if !model.hasRead { await model.read() }
            }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasRead {
            ProgressView("Reading Network Addresses…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.interfaces.isEmpty {
            ContentUnavailableView {
                Label("No Wi-Fi or Ethernet", systemImage: "network.slash")
            } description: {
                Text("This Mac has no Wi-Fi or Ethernet port turned on right now.")
            } actions: {
                Button("Read Again") { Task { await model.read() } }
            }
        } else {
            Form {
                Section {
                    Picker("New Addresses", selection: $model.style) {
                        ForEach(AddressStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(styleNote)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.interfaces) { interface in
                    InterfaceSection(model: model, interface: interface) { restores in
                        asking = Request(interface: interface, restores: restores)
                    }
                }
            }
            .formStyle(.grouped)
        }
    }

    private var styleNote: String {
        let style = model.style == .sameMaker
            ? String(localized: "Same Maker keeps the first half of the address, which names who made the hardware, so the Mac still looks like what it is.")
            : String(localized: "Random makes up the whole address, marked as set by software, the way Private Wi-Fi Addresses are.")
        return style + " " + String(localized: "A new address lasts until the Mac restarts.")
    }

    private var subtitle: String {
        guard model.hasRead else { return String(localized: "Reading…") }
        return model.interfaces.count == 1 ? String(localized: "1 port") : String(localized: "\(model.interfaces.count) ports")
    }

    private func title(for request: Request) -> String {
        request.restores
            ? String(localized: "Restore the \(request.interface.name) Address?")
            : String(localized: "Give \(request.interface.name) a New Address?")
    }

    private func message(for request: Request) -> String {
        let offline = request.interface.isWiFi
            ? String(localized: "Wi-Fi turns off and on, so you'll be offline for a few seconds.")
            : String(localized: "The connection may drop for a moment.")
        return offline + " " + String(localized: "macOS asks for an administrator password.")
    }
}

/// One port: the address it uses, where that comes from, what it came with, and the buttons.
private struct InterfaceSection: View {
    let model: NetworkIdentityModel
    let interface: NetworkInterface
    let ask: (_ restores: Bool) -> Void

    var body: some View {
        Section {
            LabeledContent("Address") {
                HStack(spacing: Design.spacingS) {
                    OriginBadge(origin: model.origin(of: interface))
                    if let address = model.shownAddress(of: interface) {
                        Text(address)
                            .monospaced()
                            .textSelection(.enabled)
                    }
                }
            }
            LabeledContent("Hardware Address") {
                Text(interface.hardware)
                    .monospaced()
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: Design.spacingS) {
                if model.changing == interface.device {
                    ProgressView()
                        .controlSize(.small)
                    Text("Changing…")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Restore…") { ask(true) }
                    .disabled(!canRestore || model.changing != nil)
                    .help("Go back to the address it came with")
                Button("Randomize…") { ask(false) }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.changing != nil)
                    .help("Give it a new address until the Mac restarts")
            }
        } header: {
            HStack(spacing: Design.spacingS) {
                Text(interface.name)
                Text(interface.device)
                    .foregroundStyle(.secondary)
                    .monospaced()
            }
        } footer: {
            if interface.isWiFi {
                HStack(alignment: .firstTextBaseline, spacing: Design.spacingM) {
                    Text("macOS can use a private address for each Wi-Fi network on its own. While Private Wi-Fi Address is on for a network, macOS may replace an address set here when Wi-Fi joins it.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Wi-Fi Settings…") {
                        if let url = SettingsPane.wifi.url { NSWorkspace.shared.open(url) }
                    }
                }
            }
        }
    }

    /// Only an address someone changed can be restored; macOS's private one is already its own choice.
    private var canRestore: Bool {
        switch model.origin(of: interface) {
        case .sammy, .other: true
        case .hardware, .hidden, .privateWiFi: false
        }
    }
}

/// Where the address comes from, in a soft capsule.
private struct OriginBadge: View {
    let origin: AddressOrigin

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: .capsule)
            .help(origin == .hidden ? String(localized: "macOS doesn't show apps the Wi-Fi address in use. Sammy still checks each change it makes.") : "")
    }

    private var title: String {
        switch origin {
        case .hardware: String(localized: "Hardware")
        case .hidden: String(localized: "Hidden by macOS")
        case .privateWiFi: String(localized: "Private Wi-Fi Address")
        case .sammy: String(localized: "Set by Sammy")
        case .other: String(localized: "Changed")
        }
    }

    private var color: Color {
        switch origin {
        case .hardware, .hidden: .secondary
        case .privateWiFi, .sammy: .green
        case .other: .orange
        }
    }
}
