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
            .startOnce(unless: model.hasRead) { await model.read() }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasRead {
            ProgressView("Reading Network Addresses…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.interfaces.isEmpty, model.names.names == nil, model.mac == nil {
            ContentUnavailableView {
                Label("No Wi-Fi or Ethernet", systemImage: "network.slash")
            } description: {
                Text("This Mac has no Wi-Fi or Ethernet port turned on right now.")
            } actions: {
                Button("Read Again") { Task { await model.read() } }
            }
        } else {
            Form {
                if let mac = model.mac {
                    ThisMacSection(mac: mac)
                }
                if let names = model.names.names {
                    NamesSection(model: model, names: names) { asking = $0 ? model.names.original.map(Request.restoreName) : .name(model.names.genericName()) }
                }
                EncryptedDNSSection(model: model.dns)
                if !model.interfaces.isEmpty {
                    Section {
                        LabeledSegmentedPicker("New Addresses", selection: $model.style, options: AddressStyle.allCases, name: \.title) { Text($0.title) }
                        if model.interfaces.contains(where: \.isWiFi) {
                            Picker("Change Wi-Fi Address", selection: $model.schedule) {
                                ForEach(AddressSchedule.allCases) { schedule in
                                    Text(schedule.title).tag(schedule)
                                }
                            }
                        }
                    } footer: {
                        VStack(alignment: .leading, spacing: Design.spacingXS) {
                            Text(styleNote)
                            if model.interfaces.contains(where: \.isWiFi) {
                                Text(scheduleNote)
                            }
                        }
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if model.interfaces.contains(where: \.isWiFi) {
                    PrivateWiFiSection()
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

    /// When the schedule changes it and what that costs. macOS's own way, which needs no
    /// password, has its own section.
    private var scheduleNote: String {
        let when: String? = switch model.schedule {
        case .never: String(localized: "Each change asks for the password. Private Wi-Fi Address, below, changes it without one.")
        case .atLogin: String(localized: "While Sammy is open, Wi-Fi gets a new address once after each login, and macOS asks for the password.")
        default: model.nextScheduled.map {
            String(localized: "While Sammy is open, Wi-Fi gets a new address on schedule, and macOS asks for the password each time. Next one: \($0.formatted(date: Calendar.current.isDateInToday($0) ? .omitted : .abbreviated, time: .shortened)).")
        }
        }
        return when ?? ""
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

/// What any app can read about this Mac, and which of it can change.
private struct ThisMacSection: View {
    let mac: MacIdentity

    var body: some View {
        Section {
            if let model = mac.modelName ?? mac.modelIdentifier {
                LabeledContent("Model") {
                    HStack(spacing: Design.spacingS) {
                        Text(model)
                        if mac.modelName != nil, let identifier = mac.modelIdentifier {
                            Text(identifier)
                                .monospaced()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .textSelection(.enabled)
                }
            }
            if let serial = mac.serialNumber {
                builtIn("Serial Number", serial)
            }
            if let uuid = mac.hardwareUUID {
                builtIn("Hardware UUID", uuid)
            }
            LabeledContent("Full Name") {
                HStack(spacing: Design.spacingS) {
                    Text(mac.fullName)
                        .textSelection(.enabled)
                    Button("Users & Groups…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Users-Groups-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                    .help("Change your full name in Users & Groups settings")
                        .buttonStyle(.glass)
                }
            }
            LabeledContent("Account Name") {
                Text(mac.accountName)
                    .monospaced()
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("This Mac")
        } footer: {
            Text("Any app can read these without asking, and the names and addresses below. Apps save your full name in documents as the author. The serial number and hardware UUID are built into the Mac: faking them would mean turning off its boot security, so Sammy doesn't.")
                .foregroundStyle(.secondary)
        }
    }

    private func builtIn(_ title: LocalizedStringKey, _ value: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: Design.spacingS) {
                Badge(title: String(localized: "Built In"), color: .secondary)
                    .help("Can't be changed")
                Text(value)
                    .monospaced()
                    .textSelection(.enabled)
            }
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
                    .buttonStyle(.glass)
                Button("Use a Generic Name…") { ask(false) }
                    .buttonStyle(.glassProminent)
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

/// Website lookups, encrypted: which service is set up, and choosing another.
private struct EncryptedDNSSection: View {
    @Bindable var model: EncryptedDNSModel

    var body: some View {
        Section {
            Picker("Service", selection: $model.choice) {
                ForEach(EncryptedDNS.allCases) { Text($0.title).tag($0) }
            }
            LabeledContent {
                HStack(spacing: Design.spacingS) {
                    if model.installed != nil {
                        Button("Remove in Settings…") { model.showInSettings() }
                            .buttonStyle(.glass)
                            .help("Only you can remove a profile: select it, then click the minus button")
                    }
                    if model.waiting != nil {
                        Button("Open Settings…") { model.showInSettings() }
                            .buttonStyle(.glass)
                    }
                    Button("Set Up…") { model.setUp() }
                        .buttonStyle(.glassProminent)
                        .disabled(!model.hasRead || model.installed == model.choice)
                }
            } label: {
                Text(status)
                if let waiting = model.waiting {
                    Text("In Device Management, double-click Encrypted DNS (\(waiting.title)) and click Install.")
                }
            }
        } header: {
            Text("Encrypted DNS")
        } footer: {
            Text("Hides which websites you look up from whoever runs the network. Quad9 also blocks sites known to be harmful. It covers every network, and a VPN uses its own instead. macOS asks you to approve it in System Settings.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.read() }
        }
        .alert("Couldn't Set Up Encrypted DNS", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var status: String {
        if model.waiting != nil { return String(localized: "Waiting for Your Approval") }
        guard model.hasRead else { return String(localized: "Couldn't Check") }
        if let installed = model.installed { return String(localized: "Using \(installed.title)") }
        return String(localized: "Not Set Up")
    }
}

/// macOS's own choice of Wi-Fi address for each network, which needs no password and lasts,
/// unlike an address set with ifconfig on Apple silicon.
private struct PrivateWiFiSection: View {
    var body: some View {
        Section {
            mode("Rotating", detail: "A new address every so often, on its own and without a password. The most private.",
                 symbol: "arrow.triangle.2.circlepath", isBest: true)
            mode("Fixed", detail: "One address for that network, different from every other network's.", symbol: "pin")
            mode("Off", detail: "The hardware address, for networks that only let in devices they know.", symbol: "cpu")
            LabeledContent("Choose for Each Network") {
                Button("Wi-Fi Settings…") {
                    if let url = SettingsPane.wifi.url { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(.glass)
            }
        } header: {
            Text("Private Wi-Fi Address")
        } footer: {
            Text("In Wi-Fi settings, click Details… next to a network and choose its Private Wi-Fi Address. On Apple silicon with recent macOS, an address set with a password above often doesn't last, because macOS puts its own back when Wi-Fi rejoins; Rotating is the reliable way. macOS keeps the choice for each network, and Sammy can't read or change it.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func mode(_ title: LocalizedStringKey, detail: LocalizedStringKey, symbol: String, isBest: Bool = false) -> some View {
        LabeledContent {
            if isBest { Badge("Most Reliable", color: .green) }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: symbol)
            }
        }
        .accessibilityElement(children: .combine)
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
                    .buttonStyle(.glass)
                Button("Randomize…") { ask(false) }
                    .buttonStyle(.glassProminent)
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
                Text("While Private Wi-Fi Address is on for a network, macOS may replace an address set here when Wi-Fi joins it.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
