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
    /// Changes the setting: a value in the control's stored form, or nil for an action.
    let change: (Value?) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Design.spacingL) {
            VStack(alignment: .leading, spacing: Design.spacingXS) {
                HStack(spacing: 6) {
                    Text(setting.title)
                        .font(.body.weight(.medium))
                    if pending != nil {
                        Text("Pending")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.blue)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.blue.opacity(0.14), in: .capsule)
                            .help("Waits for an administrator password. Apply it from the bar at the bottom.")
                    } else if isChanged {
                        Circle()
                            .fill(.tint)
                            .frame(width: 6, height: 6)
                            .help("Changed from the macOS default")
                            .accessibilityHidden(true)
                    }
                }
                Text(setting.note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Design.spacingS) {
                    RatingBadge(rating: setting.rating)
                    Text(setting.tags.sorted { $0.rawValue < $1.rawValue }.map(\.title).joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    RequirementIcons(setting: setting)
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityValue(pending != nil ? Text("Pending, waiting for an administrator password") : isChanged ? Text("Changed from the macOS default") : Text(""))

            VStack(alignment: .trailing, spacing: Design.spacingXS) {
                SettingControl(setting: setting, reading: shownReading, blocker: blocker, change: change)
                if let suggestion {
                    Text("Suggested: \(suggestion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, Design.spacingS)
    }

    /// What the control shows: a pending change as if it were made.
    private var shownReading: Reading? {
        guard let pending else { return reading }
        return pending.value.map { .value($0, isDefault: false) } ?? .action(done: true)
    }

    /// Sammy's suggestion, when the Mac isn't set that way.
    private var suggestion: String? {
        guard case .value(let value, _) = shownReading, let suggested = setting.suggested, !value.matches(suggested) else { return nil }
        return ValueLabel.text(suggested, for: setting)
    }
}

/// Recommended, Optional, or Risky, in a soft color, like ShutUp10's.
struct RatingBadge: View {
    let rating: Rating

    var body: some View {
        Text(rating.title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: .capsule)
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
                } else if case .action(let button) = setting.control {
                    Button(button) { confirmsAction = true }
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
        case .choice(let choices, _):
            Picker(setting.title, selection: Binding(get: { value }, set: { change($0) })) {
                ForEach(choices, id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
                if !choices.contains(where: { $0.value.matches(value) }) {
                    Text(ValueLabel.text(value, for: setting)).tag(value)
                }
            }
            .labelsHidden()
            .fixedSize()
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
                .frame(width: 200)
                .onSubmit { if draft != text { commit(draft) } }
            if kind == .folder {
                Button("Choose…") { chooseFolder() }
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
