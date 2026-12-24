import AppKit
import SwiftUI

/// One setting in the list: what it is and why, its rating and tags, and what it's set to now.
struct SettingRow: View {
    let setting: Setting
    let reading: Reading?
    let isChanged: Bool
    /// Why it can't be changed right now, or nil when it can.
    let blocker: String?
    /// An admin change waiting for the administrator password.
    let pending: SettingsModel.PendingChange?
    /// A change waiting in the restart queue.
    let queued: SettingsModel.PendingChange?
    /// macOS changed it back right after Sammy set it.
    let notKept: Bool
    /// Something changed it after Sammy set it, found when Sammy opened.
    let changedSince: Bool
    /// Changes the setting: a value in the control's stored form, or nil for an action.
    let change: (Value?) -> Void
    @Environment(\.rowDisplay) private var display

    var body: some View {
        HStack(alignment: .top, spacing: Design.spacingL) {
            VStack(alignment: .leading, spacing: Design.spacingXS) {
                HStack(spacing: 6) {
                    Text(setting.title)
                        .font(.body.weight(.medium))
                    if notKept {
                        StateBadge(title: "Not Kept", color: .red)
                            .help("macOS changed this back right after Sammy set it, so this macOS probably doesn't support it. Undo puts it back as it was.")
                    } else if queued != nil {
                        StateBadge(title: "Waits for Restart", color: .purple)
                            .help("Applies right before the Mac restarts. Use Restart and Apply at the bottom.")
                    } else if pending != nil {
                        StateBadge(title: "Not Applied Yet", color: .blue)
                            .help("Waits for an administrator password. Apply it from the bar at the bottom.")
                    } else if changedSince {
                        StateBadge(title: "Changed Since", color: .orange)
                            .help("macOS, an update, or System Settings changed this after Sammy set it. Apply Again, at the top, sets it back.")
                    } else if isChanged {
                        Circle()
                            .fill(.tint)
                            .frame(width: 6, height: 6)
                            .help("Changed from the macOS default")
                            .accessibilityHidden(true)
                    }
                }
                if display.showsNotes {
                    Text(setting.note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: Design.spacingS) {
                    RatingBadge(rating: setting.rating)
                    if display.showsTags {
                        Text(setting.tags.sorted { $0.rawValue < $1.rawValue }.map(\.title).joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    RequirementIcons(setting: setting)
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityValue(
                notKept ? Text("Not kept: macOS changed it back")
                    : queued != nil ? Text("Waiting for a restart")
                    : pending != nil ? Text("Not applied yet, waiting for an administrator password")
                    : changedSince ? Text("Changed since Sammy set it")
                    : isChanged ? Text("Changed from the macOS default") : Text("")
            )

            VStack(alignment: .trailing, spacing: Design.spacingXS) {
                SettingControl(setting: setting, reading: shownReading, blocker: blocker, change: change)
                if display.showsRecommendations, let recommendation = Recommendation(for: setting, shown: shownReading) {
                    RecommendationLine(recommendation: recommendation, canUse: blocker == nil && shownReading != nil) {
                        change(recommendation.value)
                    }
                }
            }
        }
        .padding(.vertical, Design.spacingS)
    }

    /// What the control shows: a pending change as if it were made.
    private var shownReading: Reading? {
        guard let held = queued ?? pending else { return reading }
        return held.value.map { .value($0, isDefault: false) } ?? .action(done: true)
    }

}

/// "Recommended: Off", with a checkmark when the Mac already matches, or a Use button when it
/// doesn't. The same words on every row, so the switch beside it is never a guess.
private struct RecommendationLine: View {
    let recommendation: Recommendation
    let canUse: Bool
    let use: () -> Void

    var body: some View {
        HStack(spacing: Design.spacingXS) {
            Text("Recommended: \(recommendation.text)")
                .font(.caption)
                .foregroundStyle(recommendation.isFollowed ? .green : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if recommendation.isFollowed {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
            } else {
                Button("Use", action: use)
                    .controlSize(.small)
                    .disabled(!canUse)
                    .help("Set it to \(recommendation.text)")
                    .accessibilityLabel(Text("Use the recommended setting, \(recommendation.text)"))
                    .buttonStyle(.glass)
            }
        }
        .frame(maxWidth: 260, alignment: .trailing)
        .accessibilityElement(children: recommendation.isFollowed ? .combine : .contain)
        .accessibilityValue(recommendation.isFollowed ? Text("Matches") : Text(""))
    }
}

/// A short state beside the title, like Not Applied Yet.
private struct StateBadge: View {
    let title: LocalizedStringKey
    let color: Color

    var body: some View {
        Badge(title, color: color)
    }
}

/// Recommended, Optional, or Risky, in a soft color, like ShutUp10's.
struct RatingBadge: View {
    let rating: Rating

    var body: some View {
        Badge(rating.title, color: color)
            .accessibilityLabel(Text("Rating: \(rating.title)"))
    }

    private var color: Color {
        switch rating {
        case .recommended: .green
        case .optional: .orange
        case .risky: .red
        }
    }
}

/// Small icons for what a setting asks of you: an admin password, Full Disk Access, a logout,
/// a restart, or that it can't be undone.
private struct RequirementIcons: View {
    let setting: Setting

    var body: some View {
        HStack(spacing: 5) {
            ForEach(requirements, id: \.symbol) { requirement in
                Image(systemName: requirement.symbol)
                    .help(requirement.help)
                    .accessibilityLabel(requirement.help)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var requirements: [(symbol: String, help: String)] {
        var list: [(String, String)] = []
        if setting.needsAdmin { list.append(("lock", String(localized: "Asks for an administrator password"))) }
        if setting.needs.contains(.loginPassword) { list.append(("key", String(localized: "Asks for your login password"))) }
        if setting.needs.contains(.fullDiskAccess) { list.append(("externaldrive.badge.checkmark", String(localized: "Needs Full Disk Access"))) }
        if setting.needs.contains(.logout) { list.append(("rectangle.portrait.and.arrow.right", String(localized: "Applies after logging out"))) }
        if setting.waitsForRestart { list.append(("restart.circle", String(localized: "Waits for a restart to apply"))) }
        if setting.needs.contains(.cannotUndo) { list.append(("exclamationmark.triangle", String(localized: "Can't be undone"))) }
        return list
    }
}

/// What the setting is set to now, as the control that changes it.
private struct SettingControl: View {
    let setting: Setting
    let reading: Reading?
    let blocker: String?
    let change: (Value?) -> Void

    @State private var confirmsAction = false
    @State private var typesCustom = false
    @State private var customText = ""

    /// The menu item that opens the field for typing your own value.
    private static let customTag = Value.string("sammy.custom")

    var body: some View {
        Group {
            switch reading {
            case nil:
                ProgressView()
                    .controlSize(.small)
            case .unknown(let reason):
                Label(unknownText(reason), systemImage: reason == .needsFullDiskAccess ? "lock" : "questionmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .notSet:
                Text("macOS Default")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .action(let done):
                if done {
                    Label("Done", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else if case .action(let button) = setting.control, setting.isGuide {
                    Button(button) { change(nil) }
                        .buttonStyle(.glass)
                } else if case .action(let button) = setting.control {
                    Button(button) { confirmsAction = true }
                        .buttonStyle(.glass)
                        .confirmationDialog(Text("\(setting.title)?"), isPresented: $confirmsAction) {
                            Button(button, role: setting.needs.contains(.cannotUndo) ? .destructive : nil) { change(nil) }
                        } message: {
                            Text(setting.needs.contains(.cannotUndo) ? "This can't be undone." : "You can undo this with ⌘Z or from History.")
                        }
                }
            case .value(let value, _):
                control(for: value)
            }
        }
        .disabled(blocker != nil)
        .help(blocker ?? "")
    }

    @ViewBuilder
    private func control(for value: Value) -> some View {
        switch setting.control {
        case .toggle(let on, let off):
            Toggle(setting.title, isOn: Binding(
                get: { setting.isOn(value) ?? false },
                set: { change($0 ? on : off) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
        case .choice(let choices, let allowsOther):
            Picker(setting.title, selection: Binding(get: { value }, set: { picked in
                if picked == Self.customTag {
                    customText = ValueLabel.text(value, for: setting)
                    typesCustom = true
                } else {
                    change(picked)
                }
            })) {
                ForEach(choices, id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
                if !choices.contains(where: { $0.value.matches(value) }) {
                    Text(ValueLabel.text(value, for: setting)).tag(value)
                }
                if allowsOther {
                    Divider()
                    Text("Custom…").tag(Self.customTag)
                }
            }
            .labelsHidden()
            .fixedSize()
            .popover(isPresented: $typesCustom, arrowEdge: .bottom) {
                CustomAddresses(text: $customText) { addresses in
                    typesCustom = false
                    change(.strings(addresses))
                }
            }
        case .number(let range, let step, let unit):
            NumberControl(title: setting.title, value: value.number ?? 0, range: range, step: step, unit: unit) { change(.double($0)) }
        case .text(let kind):
            TextControl(title: setting.title, text: ValueLabel.text(value, for: setting), kind: kind) { change(.string($0)) }
        case .action:
            EmptyView()
        }
    }

    private func unknownText(_ reason: Unreadable) -> String {
        switch reason {
        case .needsFullDiskAccess: String(localized: "Needs Full Disk Access")
        case .neverOpened(let app): String(localized: "Open \(app.rawValue) Once First")
        case .unavailable: String(localized: "Not on This Mac")
        case .failed: String(localized: "Couldn't Read")
        }
    }
}

/// A number you can type or step, with its unit. It changes the setting once typing is done.
private struct NumberControl: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: NumberUnit
    let commit: (Double) -> Void

    var body: some View {
        HStack(spacing: Design.spacingXS) {
            TextField(title, value: Binding(get: { value }, set: { commit(clamped($0)) }), format: format)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 64)
            Text(unit == .seconds ? "s" : "pt")
                .foregroundStyle(.secondary)
            Stepper(title, value: Binding(get: { value }, set: { commit(clamped($0)) }), in: range, step: step)
                .labelsHidden()
        }
    }

    private var format: FloatingPointFormatStyle<Double> {
        unit.isWhole ? .number.precision(.fractionLength(0)) : .number.precision(.fractionLength(0...3))
    }

    private func clamped(_ number: Double) -> Double {
        min(max(number, range.lowerBound), range.upperBound)
    }
}

/// Text that changes the setting when you press Return. Folders also get a Choose button.
private struct TextControl: View {
    let title: String
    let text: String
    let kind: TextKind
    let commit: (String) -> Void

    @State private var draft = ""

    var body: some View {
        HStack(spacing: Design.spacingS) {
            TextField(title, text: $draft)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: kind == .message ? 280 : 200)
                .onSubmit { if draft != text { commit(draft) } }
            if kind == .folder {
                Button("Choose…") { chooseFolder() }
                    .buttonStyle(.glass)
            }
        }
        .onAppear { draft = text }
        .onChange(of: text) { draft = text }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        commit(url.path)
    }
}

/// Type your own DNS servers, separated by spaces.
private struct CustomAddresses: View {
    @Binding var text: String
    let commit: ([String]) -> Void

    private var addresses: [String]? {
        AdminCommand.dnsAddresses(from: text).flatMap { $0.isEmpty ? nil : $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.spacingS) {
            Text("DNS Servers")
                .font(.headline)
            TextField("9.9.9.9 149.112.112.112", text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
                .onSubmit { if let addresses { commit(addresses) } }
            Text(addresses == nil && !text.isEmpty ? "Use IPv4 or IPv6 addresses, separated by spaces." : "Separate addresses with spaces.")
                .font(.caption)
                .foregroundStyle(addresses == nil && !text.isEmpty ? .red : .secondary)
            HStack {
                Spacer()
                Button("Set") { if let addresses { commit(addresses) } }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(addresses == nil)
            }
        }
        .padding(Design.spacingL)
        .capsuleControls()
    }
}
