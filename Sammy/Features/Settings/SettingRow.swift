import SwiftUI

/// One setting in the list: what it is and why, its rating and tags, and what it's set to now.
struct SettingRow: View {
    let setting: Setting
    let reading: Reading?
    let isChanged: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Design.spacingL) {
            VStack(alignment: .leading, spacing: Design.spacingXS) {
                HStack(spacing: 6) {
                    Text(setting.title)
                        .font(.body.weight(.medium))
                    if isChanged {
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
            .accessibilityValue(isChanged ? Text("Changed from the macOS default") : Text(""))

            VStack(alignment: .trailing, spacing: Design.spacingXS) {
                SettingControl(setting: setting, reading: reading)
                if let suggestion {
                    Text("Suggested: \(suggestion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, Design.spacingS)
    }

    /// Sammy's suggestion, when the Mac isn't set that way.
    private var suggestion: String? {
        guard case .value(let value, _) = reading, let suggested = setting.suggested, !value.matches(suggested) else { return nil }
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

/// What the setting is set to now, as the control that will change it. Changing settings comes
/// in the next step, so for now the controls only show.
private struct SettingControl: View {
    let setting: Setting
    let reading: Reading?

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
                    Button(button) {}
                }
            case .value(let value, _):
                control(for: value)
            }
        }
        .disabled(true)
    }

    @ViewBuilder
    private func control(for value: Value) -> some View {
        switch setting.control {
        case .toggle:
            Toggle(setting.title, isOn: .constant(setting.isOn(value) ?? false))
                .toggleStyle(.switch)
                .labelsHidden()
        case .choice(let choices, _):
            Picker(setting.title, selection: .constant(value)) {
                ForEach(choices, id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
                if !choices.contains(where: { $0.value.matches(value) }) {
                    Text(ValueLabel.text(value, for: setting)).tag(value)
                }
            }
            .labelsHidden()
            .fixedSize()
        case .number(_, _, let unit):
            Text(ValueLabel.number(value.number ?? 0, unit: unit))
                .monospacedDigit()
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(.quaternary, in: .capsule)
        case .text:
            Text(ValueLabel.text(value, for: setting))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 220, alignment: .trailing)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(.quaternary, in: .capsule)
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
