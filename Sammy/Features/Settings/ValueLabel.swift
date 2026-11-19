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
