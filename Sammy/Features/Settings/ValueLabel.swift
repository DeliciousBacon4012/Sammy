import Foundation

/// How a setting's value reads in words: "On", "Scale", "0.25 s", "Quad9, blocks known malware".
nonisolated enum ValueLabel {
    static func text(_ value: Value, for setting: Setting) -> String {
        switch setting.control {
        case .toggle:
            setting.isOn(value) == true ? String(localized: "On") : String(localized: "Off")
        case .choice(let choices, _):
            choices.first { $0.value.matches(value) }?.label ?? custom(value)
        case .number(_, _, let unit):
            number(value.number ?? 0, unit: unit)
        case .text, .action:
            custom(value)
        }
    }

    static func number(_ number: Double, unit: NumberUnit) -> String {
        switch unit {
        case .seconds: "\(number.formatted(.number.precision(.fractionLength(0...3)))) s"
        case .points: "\(Int(number.rounded())) pt"
        }
    }

    private static func custom(_ value: Value) -> String {
        switch value {
        case .bool(let on): on ? String(localized: "On") : String(localized: "Off")
        case .int(let number): number.formatted()
        case .double(let number): number.formatted()
        case .string(let text): text
        case .strings(let list): list.isEmpty ? String(localized: "Automatic") : list.joined(separator: ", ")
        }
    }
}

/// Sammy's recommendation for a setting, shown on every row: what it is in words, and whether
/// the Mac already follows it.
nonisolated struct Recommendation: Equatable {
    /// The recommended value in the control's stored form.
    let value: Value
    /// "Off", "Scale", "0.25 s".
    let text: String
    let isFollowed: Bool

    /// Nil for one-time actions, which have nothing to recommend between.
    init?(for setting: Setting, shown reading: Reading?) {
        guard let suggested = setting.suggested else { return nil }
        value = suggested
        text = ValueLabel.text(suggested, for: setting)
        isFollowed = reading?.value?.matches(suggested) ?? false
    }
}
