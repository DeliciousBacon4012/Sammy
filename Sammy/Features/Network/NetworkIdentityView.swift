import AppKit
import SwiftUI

/// Network Identity: how the Mac shows itself on a network. Its names, with a generic one in
/// one click, and each Wi-Fi and Ethernet port's address, with Randomize and Restore. Every
/// change asks first.
struct NetworkIdentityView: View {
    @Bindable var model: NetworkIdentityModel
    @State private var asking: Request?

    /// A change waiting for the user to confirm it.
    private enum Request: Identifiable {
        case address(NetworkInterface, restores: Bool)
        case name(String)
        case restoreName(NetworkNames)

        var id: String {
            switch self {
            case .address(let interface, let restores): interface.device + (restores ? "-restore" : "-randomize")
            case .name(let name): "name-" + name
            case .restoreName: "restore-name"
            }
        }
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
                    .disabled(model.isBusy)
                    .help("Read the names and addresses again (⌘R)")
                }
            }
            .confirmationDialog(
                asking.map { title(for: $0) } ?? "",
                isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                presenting: asking
            ) { request in
                Button(confirmTitle(for: request)) {
                    Task {
                        switch request {
                        case .address(let interface, true): await model.restore(interface)
                        case .address(let interface, false): await model.randomize(interface)
                        case .name(let name): await model.names.useGeneric(name)
                        case .restoreName: await model.names.restore()
                        }
                    }
                }
            } message: { request in
                Text(message(for: request))
            }
            .alert(
                model.errorMessage == nil ? Text("Couldn't Change the Name") : Text("Couldn't Change the Address"),
                isPresented: Binding(get: { model.errorMessage != nil || model.names.errorMessage != nil }, set: { if !$0 { clearErrors() } })
            ) {
                Button("OK") { clearErrors() }
            } message: {
                Text(model.errorMessage ?? model.names.errorMessage ?? "")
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
        } else if model.interfaces.isEmpty, model.names.names == nil {
            ContentUnavailableView {
                Label("No Wi-Fi or Ethernet", systemImage: "network.slash")
            } description: {
                Text("This Mac has no Wi-Fi or Ethernet port turned on right now.")
            } actions: {
                Button("Read Again") { Task { await model.read() } }
            }
        } else {
            Form {
                if let names = model.names.names {
                    NamesSection(model: model, names: names) { asking = $0 ? model.names.original.map(Request.restoreName) : .name(model.names.genericName()) }
                }
                if !model.interfaces.isEmpty {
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
                }
                ForEach(model.interfaces) { interface in
                    InterfaceSection(model: model, interface: interface) { restores in
                        asking = .address(interface, restores: restores)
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

    private func clearErrors() {
        model.errorMessage = nil
        model.names.errorMessage = nil
    }

    private func title(for request: Request) -> String {
        switch request {
        case .address(let interface, let restores):
            restores
                ? String(localized: "Restore the \(interface.name) Address?")
                : String(localized: "Give \(interface.name) a New Address?")
        case .name(let name): String(localized: "Call This Mac “\(name)”?")
        case .restoreName(let names): String(localized: "Call This Mac “\(names.computer)” Again?")
        }
    }

    private func confirmTitle(for request: Request) -> String {
        switch request {
        case .address(_, let restores): restores ? String(localized: "Restore") : String(localized: "Randomize")
        case .name: String(localized: "Change Name")
        case .restoreName: String(localized: "Restore")
        }
    }

    private func message(for request: Request) -> String {
        let password = String(localized: "macOS asks for an administrator password.")
        switch request {
        case .address(let interface, _):
            let offline = interface.isWiFi
                ? String(localized: "Wi-Fi turns off and on, so you'll be offline for a few seconds.")
                : String(localized: "The connection may drop for a moment.")
            return offline + " " + password
        case .name:
            let before = model.names.original?.computer ?? model.names.names?.computer ?? ""
            return String(localized: "AirDrop, Sharing, and networks see the new name, and it stays after a restart. Restore puts “\(before)” back.") + " " + password
        case .restoreName:
            return password
        }
    }
}

/// The names the Mac goes by, and a generic one in one click.
private struct NamesSection: View {
    let model: NetworkIdentityModel
    let names: NetworkNames
    let ask: (_ restores: Bool) -> Void

    var body: some View {
        Section {
            LabeledContent("Computer Name") {
                HStack(spacing: Design.spacingS) {
                    if ComputerNames.isGeneric(names.computer) {
                        Badge(title: String(localized: "Generic"), color: .green)
                    } else if ComputerNames.includesOwner(names.computer) {
                        Badge(title: String(localized: "Includes a Name"), color: .orange)
                    }
                    Text(names.computer)
                        .textSelection(.enabled)
                }
            }
            LabeledContent("Local Hostname") {
                Text(names.local + ".local")
                    .monospaced()
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
            }
            if let host = names.host {
                LabeledContent("Hostname") {
                    Text(host)
                        .monospaced()
                        .textSelection(.enabled)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: Design.spacingS) {
                if model.names.isChanging {
                    ProgressView()
                        .controlSize(.small)
                    Text("Changing…")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Restore…") { ask(true) }
                    .disabled(!model.names.canRestore || model.isBusy)
                    .help("Go back to the name this Mac had before")
                Button("Use a Generic Name…") { ask(false) }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy)
                    .help("Call this Mac what Macs are called out of the box")
            }
        } header: {
            Text("Names")
        } footer: {
            Text("Nearby devices see the computer name in AirDrop and Sharing, and networks you join see the local hostname. A generic name, like the ones Macs come with, says nothing about who owns this Mac.")
                .foregroundStyle(.secondary)
        }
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
                    .disabled(!canRestore || model.isBusy)
                    .help("Go back to the address it came with")
                Button("Randomize…") { ask(false) }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy)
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

/// A word in a soft capsule.
private struct Badge: View {
    let title: String
    let color: Color

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: .capsule)
    }
}

/// Where the address comes from.
private struct OriginBadge: View {
    let origin: AddressOrigin

    var body: some View {
        Badge(title: title, color: color)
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
