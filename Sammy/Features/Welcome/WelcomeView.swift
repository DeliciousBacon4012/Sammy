import AppKit
import SwiftUI

/// The window shown on Sammy's first launch: what Sammy does, then a checklist of what it needs
/// from macOS, each with its live status, why it's asked for, and a button to the page of
/// System Settings that changes it. Done, Esc, or closing it any other way puts it away.
struct WelcomeView: View {
    let loginItem: LoginItem
    let isDryRun: Bool
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var checklist: WelcomeChecklist?

    static let shownKey = "welcomeShown"

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.top, Design.spacingXL)
                .padding(.horizontal, Design.spacingXL)
            if let checklist {
                WelcomeChecklistForm(checklist: checklist)
            } else {
                Spacer()
            }
            HStack {
                Spacer()
                Button("Done") { dismissWindow(id: WindowID.welcome) }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
                    .buttonStyle(.glass)
            }
            .padding(.horizontal, Design.spacingXL)
            .padding(.top, Design.spacingS)
            .padding(.bottom, Design.spacingL)
        }
        .frame(width: 620, height: 780)
        .capsuleControls()
        .task {
            if checklist == nil { checklist = WelcomeChecklist(loginItem: loginItem, isDryRun: isDryRun) }
        }
        .task(id: checklist?.isComplete) {
            guard let checklist, !checklist.isComplete else { return }
            await checklist.watch()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await checklist?.refresh() }
        }
        .closesOnEscape()
        // However it closes, by Done, Esc, ⌘W, or the close button, it doesn't come back.
        .onDisappear { UserDefaults.standard.set(true, forKey: Self.shownKey) }
    }

    private var header: some View {
        VStack(spacing: Design.spacingS) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text("Welcome to Sammy")
                .font(.title.weight(.semibold))
            Text("Sammy shows your Mac's hidden settings and what each one does, cleans up what apps leave behind, and finds what shouldn't be there. Nothing changes until you say so.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
                .fixedSize(horizontal: false, vertical: true)
            GlassEffectContainer(spacing: Design.spacingS) {
                HStack(spacing: Design.spacingS) {
                    feature("Settings", systemImage: "switch.2")
                    feature("Clean Up", systemImage: "sparkles")
                    feature("Security", systemImage: "checkmark.shield")
                }
            }
            .padding(.top, Design.spacingXS)
        }
    }

    private func feature(_ title: LocalizedStringKey, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.callout.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .glassEffect(.regular, in: .capsule)
    }
}

enum WindowID {
    static let welcome = "welcome"
}

extension View {
    /// Opens the welcome the first time Sammy starts.
    func opensWelcomeOnFirstLaunch() -> some View {
        modifier(FirstLaunchWelcome())
    }
}

private struct FirstLaunchWelcome: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.task {
            if !UserDefaults.standard.bool(forKey: WelcomeView.shownKey) { openWindow(id: WindowID.welcome) }
        }
    }
}

/// Help › Welcome to Sammy, and Settings › General › Show Welcome Again.
struct ShowWelcomeButton: View {
    var title: LocalizedStringKey = "Welcome to Sammy"
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(title) { openWindow(id: WindowID.welcome) }
            .buttonStyle(.glass)
    }
}

/// The checklist itself, a grouped form that scrolls if larger text needs more room.
private struct WelcomeChecklistForm: View {
    let checklist: WelcomeChecklist

    var body: some View {
        Form {
            Section {
                fullDiskAccess
                appManagement
                notifications
                openAtLogin
            }
            Section {
                photos
                administrator
            }
        }
        .formStyle(.grouped)
    }

    private var fullDiskAccess: some View {
        ChecklistRow(
            symbol: "internaldrive", title: "Full Disk Access",
            reason: "To read settings kept in protected places, like Safari's, and to see every app's permissions and leftovers. Sammy reads; it changes nothing without asking.",
            state: checklist.hasFullDiskAccess ? .done : .needed,
            status: checklist.hasFullDiskAccess ? "Allowed" : "Needed"
        ) {
            if !checklist.hasFullDiskAccess {
                Button("Open System Settings…") { checklist.allowFullDiskAccess() }
                    .buttonStyle(.glass)
                if checklist.suggestsReopening {
                    Text("If Sammy is already turned on there, it may need to reopen to see it.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Reopen Sammy") { checklist.reopen() }
                        .buttonStyle(.glass)
                }
            }
        }
    }

    private var appManagement: some View {
        let state: ChecklistState = switch checklist.hasAppManagement {
        case true: .done
        case false: .needed
        case nil: .optional
        }
        return ChecklistRow(
            symbol: "app.badge.checkmark", title: "App Management",
            reason: "To update apps and move them to the Trash from Applications. macOS asks for this separately from Full Disk Access.",
            state: state,
            status: checklist.hasAppManagement == true ? "Allowed" : checklist.hasAppManagement == false ? "Needed" : "Unknown"
        ) {
            if checklist.hasAppManagement != true {
                Button("Open System Settings…") { checklist.allowAppManagement() }
                    .buttonStyle(.glass)
                if checklist.hasAppManagement == nil {
                    Text("Sammy can tell once Full Disk Access is on.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var notifications: some View {
        ChecklistRow(
            symbol: "bell.badge", title: "Notifications",
            reason: "For the camera and microphone alerts, apps that left files behind, and scans that finish while you're elsewhere.",
            state: checklist.notificationsAllowed ? .done : .optional,
            status: checklist.notificationsAllowed ? "Allowed" : "Off"
        ) {
            if !checklist.notificationsAllowed {
                Button(checklist.notificationsNotAsked ? "Allow…" : "Open System Settings…") {
                    Task { await checklist.allowNotifications() }
                }
                    .buttonStyle(.glass)
            }
        }
    }

    private var openAtLogin: some View {
        let login = checklist.loginItem
        return ChecklistRow(
            symbol: "power", title: "Open at Login",
            reason: "Sammy starts quietly in the menu bar, so schedules like wiping traces and alerts keep running.",
            state: checklist.startsAtLogin ? .done : login.needsApproval ? .needed : .optional,
            status: checklist.startsAtLogin ? "On" : login.needsApproval ? "Needs Approval" : "Off"
        ) {
            Toggle("Open Sammy at login", isOn: Binding(get: { login.isEnabled }, set: { login.setEnabled($0) }))
            if let message = login.errorMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if login.needsApproval {
                Button("Open Login Items…") { login.openLoginItemsSettings() }
                    .buttonStyle(.glass)
            }
        }
    }

    private var photos: some View {
        ChecklistRow(
            symbol: "photo.on.rectangle", title: "Photos",
            reason: "Only for Clean Up › Photos, to find duplicates, screenshots, and big videos. You can leave it off.",
            state: checklist.photosAllowed ? .done : .optional,
            status: checklist.photosAllowed ? "Allowed" : "Off"
        ) {
            if !checklist.photosAllowed {
                Button(checklist.photosNotAsked ? "Allow…" : "Open System Settings…") {
                    Task { await checklist.allowPhotos() }
                }
                    .buttonStyle(.glass)
            }
        }
    }

    private var administrator: some View {
        ChecklistRow(
            symbol: "lock", title: "Administrator Password",
            reason: checklist.isAdministrator == false
                ? "Some settings change the whole Mac, so they need an administrator's name and password. Sammy asks once for each batch and never keeps it."
                : "Some settings change the whole Mac. Sammy asks for your password once for each batch of them, and never keeps it.",
            state: checklist.isAdministrator == false ? .optional : .done,
            status: checklist.isAdministrator == false ? "Standard Account" : "Administrator"
        ) {
            EmptyView()
        }
    }
}

/// Where a row stands. Green means it's working, orange that Sammy can't do part of its job
/// without it, and gray that it's up to you.
private enum ChecklistState: Hashable {
    case done, needed, optional

    var symbol: String {
        switch self {
        case .done: "checkmark.circle.fill"
        case .needed: "exclamationmark.circle.fill"
        case .optional: "circle.dashed"
        }
    }

    var color: Color {
        switch self {
        case .done: .green
        case .needed: .orange
        case .optional: .secondary
        }
    }
}

/// One thing to allow: its symbol, name, and reason, its status on the trailing side, and
/// whatever changes it underneath. The symbols move when the status changes.
private struct ChecklistRow<Actions: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    let reason: LocalizedStringKey
    let state: ChecklistState
    let status: LocalizedStringKey
    @ViewBuilder let actions: Actions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: Design.spacingM) {
            Image(systemName: symbol)
                .font(.title2)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 32, height: 28)
                .symbolEffect(.bounce, value: state)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Design.spacingS) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title)
                            .font(.headline)
                        Spacer(minLength: Design.spacingS)
                        Label {
                            Text(status)
                        } icon: {
                            Image(systemName: state.symbol)
                                .foregroundStyle(state.color)
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .font(.callout)
                    }
                    Text(reason)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions
            }
        }
        .padding(.vertical, Design.spacingXS)
        .symbolEffectsRemoved(reduceMotion)
        .animation(.response, value: state)
        .accessibilityElement(children: .contain)
    }
}
