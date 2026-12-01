import AppKit
import SwiftUI

/// The Mac's main protections as capsules under the settings list. Each opens a popover that
/// says what it means and where to change it. Narrow windows get shorter names.
struct StatusBar: View {
    let model: SettingsModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(isCompact: false)
            row(isCompact: true)
            ScrollView(.horizontal) { row(isCompact: true) }
                .scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingS)
    }

    private func row(isCompact: Bool) -> some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                ForEach(StatusItem.allCases) { item in
                    StatusCapsule(model: model, item: item, isCompact: isCompact)
                }
            }
        }
    }
}

private struct StatusCapsule: View {
    let model: SettingsModel
    let item: StatusItem
    let isCompact: Bool
    @State private var showsDetail = false

    var body: some View {
        let state = model.status(of: item)
        Button {
            showsDetail.toggle()
        } label: {
            Label {
                Text(isCompact ? item.shortTitle(state) : item.title(state))
            } icon: {
                Image(systemName: item.symbol(state))
                    .foregroundStyle(item.tint(state))
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .accessibilityLabel(Text(item.title(state)))
        .help(item.title(state))
        .popover(isPresented: $showsDetail, arrowEdge: .top) {
            StatusDetail(model: model, item: item, state: state) { showsDetail = false }
        }
    }
}

/// What a protection does, whether it's on, and where to change it.
private struct StatusDetail: View {
    let model: SettingsModel
    let item: StatusItem
    let state: Bool?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Design.spacingS) {
            Label {
                Text(item.title(state))
            } icon: {
                Image(systemName: item.symbol(state))
                    .foregroundStyle(item.tint(state))
            }
            .font(.headline)
            Text(item.explanation(state))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let action = item.action {
                HStack {
                    Spacer()
                    Button(action.title) {
                        switch action {
                        case .open(_, let url): NSWorkspace.shared.open(url)
                        case .showInList(let id): model.reveal(id)
                        }
                        close()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, Design.spacingXS)
            }
        }
        .padding(Design.spacingL)
        .frame(width: 320)
        .capsuleControls()
    }
}

/// Where a protection is changed: a System Settings pane, or a setting in Sammy's own list.
private enum StatusAction {
    case open(LocalizedStringResource, URL)
    case showInList(String)

    var title: LocalizedStringResource {
        switch self {
        case .open(let title, _): title
        case .showInList: "Show in List"
        }
    }
}

private extension StatusItem {
    func title(_ state: Bool?) -> String {
        switch (self, state) {
        case (.fileVault, true): String(localized: "FileVault On")
        case (.fileVault, false): String(localized: "FileVault Off")
        case (.fileVault, nil): String(localized: "FileVault")
        case (.integrityProtection, true): String(localized: "SIP On")
        case (.integrityProtection, false): String(localized: "SIP Off")
        case (.integrityProtection, nil): String(localized: "SIP")
        case (.gatekeeper, true): String(localized: "Gatekeeper On")
        case (.gatekeeper, false): String(localized: "Gatekeeper Off")
        case (.gatekeeper, nil): String(localized: "Gatekeeper")
        case (.firewall, true): String(localized: "Firewall On")
        case (.firewall, false): String(localized: "Firewall Off")
        case (.firewall, nil): String(localized: "Firewall")
        case (.fullDiskAccess, false): String(localized: "No Full Disk Access")
        case (.fullDiskAccess, _): String(localized: "Full Disk Access")
        case (.account, true): String(localized: "Administrator")
        case (.account, false): String(localized: "Standard Account")
        case (.account, nil): String(localized: "Account")
        }
    }

    func shortTitle(_ state: Bool?) -> String {
        switch (self, state) {
        case (.fileVault, _): String(localized: "FileVault")
        case (.integrityProtection, _): String(localized: "SIP")
        case (.gatekeeper, _): String(localized: "Gatekeeper")
        case (.firewall, _): String(localized: "Firewall")
        case (.fullDiskAccess, _): String(localized: "Full Disk")
        case (.account, true): String(localized: "Admin")
        case (.account, false): String(localized: "Standard")
        case (.account, nil): String(localized: "Account")
        }
    }

    /// On shows a check and off a warning, so the state doesn't rest on color alone.
    /// The account type is neither good nor bad.
    func symbol(_ state: Bool?) -> String {
        if self == .account { return state == true ? "person.crop.circle.badge.checkmark" : "person.crop.circle" }
        switch state {
        case true: return "checkmark.circle.fill"
        case false: return "exclamationmark.triangle.fill"
        case nil: return "questionmark.circle"
        }
    }

    func tint(_ state: Bool?) -> Color {
        if self == .account { return .secondary }
        switch state {
        case true: return .green
        case false: return .orange
        case nil: return .secondary
        }
    }

    func explanation(_ state: Bool?) -> String {
        switch (self, state) {
        case (.fileVault, true):
            String(localized: "FileVault encrypts this Mac's disk, so a lost or stolen Mac doesn't give away your files.")
        case (.fileVault, false):
            String(localized: "FileVault is off, so anyone who has this Mac can read its disk. Turning it on encrypts everything while you keep working.")
        case (.integrityProtection, true):
            String(localized: "System Integrity Protection stops apps, even ones you give your password to, from changing macOS itself. Only macOS Recovery can turn it off.")
        case (.integrityProtection, false):
            String(localized: "System Integrity Protection is off or only partly on, so apps you give your password to can change macOS itself. To turn it back on, start up in macOS Recovery, open Terminal, and enter “csrutil enable”.")
        case (.gatekeeper, true):
            String(localized: "Gatekeeper checks that an app comes from the App Store or a developer Apple knows before it opens the first time.")
        case (.gatekeeper, false):
            String(localized: "Gatekeeper is off, so any app opens without a check, malware included.")
        case (.firewall, true):
            String(localized: "The firewall turns away connections other computers start, unless you let an app take them.")
        case (.firewall, false):
            String(localized: "The firewall is off, so any app can take connections from other computers on the same network.")
        case (.fullDiskAccess, false):
            String(localized: "Without Full Disk Access, Sammy can't read or change Safari's settings. Turn on Sammy there; if they still can't be read, quit and reopen Sammy.")
        case (.fullDiskAccess, _):
            String(localized: "Sammy has Full Disk Access, so it can read every setting, Safari's too.")
        case (.account, true):
            String(localized: "You're an administrator, so changes for the whole Mac ask for your password once.")
        case (.account, false):
            String(localized: "Changes for the whole Mac need an administrator's name and password. Using a standard account day to day is safer.")
        case (_, nil):
            String(localized: "Sammy couldn't read this.")
        }
    }

    var action: StatusAction? {
        switch self {
        case .fileVault: Self.pane("Open FileVault Settings", "x-apple.systempreferences:com.apple.preference.security?FileVault")
        case .integrityProtection: nil
        case .gatekeeper, .firewall: settingID.map(StatusAction.showInList)
        case .fullDiskAccess: Self.pane("Open Full Disk Access", "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        case .account: Self.pane("Open Users & Groups", "x-apple.systempreferences:com.apple.Users-Groups-Settings.extension")
        }
    }

    private static func pane(_ title: LocalizedStringResource, _ address: String) -> StatusAction? {
        URL(string: address).map { .open(title, $0) }
    }
}
