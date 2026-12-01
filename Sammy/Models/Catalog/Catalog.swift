import Foundation

/// Every setting Sammy knows, in list order.
nonisolated enum Catalog {
    static let all: [Setting] = desktop + input + privacyAndSecurity + apps

    static func setting(_ id: String) -> Setting? {
        all.first { $0.id == id }
    }
}

// Short ways to write catalog entries. Each fills in a `Setting`.
nonisolated extension Setting {
    static func toggle(
        _ id: String, _ category: Category, _ title: String, _ storage: Storage,
        on: Value = .bool(true), off: Value = .bool(false), suggest suggestsOn: Bool, defaultOn: Bool? = nil,
        rating: Rating, tags: Set<Tag>, note: String, owner: Bool = true,
        needs: Needs = [], relaunches: Set<RelaunchedApp> = [], waits: Bool = false, retired: String? = nil
    ) -> Setting {
        Setting(
            id: id, category: category, title: title, note: note, rating: rating, tags: tags,
            control: .toggle(on: on, off: off), storage: storage, suggested: suggestsOn ? on : off,
            macDefault: defaultOn.map { $0 ? on : off }, inOwnerSetup: owner, needs: needs, relaunches: relaunches, waitsForRestart: waits, retired: retired
        )
    }

    static func choice(
        _ id: String, _ category: Category, _ title: String, _ storage: Storage,
        _ choices: [Choice], allowsOther: Bool = false, suggest: Value, default macDefault: Value? = nil,
        rating: Rating, tags: Set<Tag>, note: String, owner: Bool = true,
        needs: Needs = [], relaunches: Set<RelaunchedApp> = [], waits: Bool = false, retired: String? = nil
    ) -> Setting {
        Setting(
            id: id, category: category, title: title, note: note, rating: rating, tags: tags,
            control: .choice(choices, allowsOther: allowsOther), storage: storage, suggested: suggest,
            macDefault: macDefault, inOwnerSetup: owner, needs: needs, relaunches: relaunches, waitsForRestart: waits, retired: retired
        )
    }

    static func number(
        _ id: String, _ category: Category, _ title: String, _ storage: Storage,
        range: ClosedRange<Double>, step: Double, unit: NumberUnit, suggest: Value, default macDefault: Value? = nil,
        rating: Rating, tags: Set<Tag>, note: String, owner: Bool = true,
        needs: Needs = [], relaunches: Set<RelaunchedApp> = [], retired: String? = nil
    ) -> Setting {
        Setting(
            id: id, category: category, title: title, note: note, rating: rating, tags: tags,
            control: .number(range: range, step: step, unit: unit), storage: storage, suggested: suggest,
            macDefault: macDefault, inOwnerSetup: owner, needs: needs, relaunches: relaunches, waitsForRestart: false, retired: retired
        )
    }

    static func text(
        _ id: String, _ category: Category, _ title: String, _ storage: Storage,
        kind: TextKind, suggest: Value?, default macDefault: Value? = nil,
        rating: Rating, tags: Set<Tag>, note: String, owner: Bool = true,
        needs: Needs = [], relaunches: Set<RelaunchedApp> = [], retired: String? = nil
    ) -> Setting {
        Setting(
            id: id, category: category, title: title, note: note, rating: rating, tags: tags,
            control: .text(kind), storage: storage, suggested: suggest,
            macDefault: macDefault, inOwnerSetup: owner, needs: needs, relaunches: relaunches, waitsForRestart: false, retired: retired
        )
    }

    static func action(
        _ id: String, _ category: Category, _ title: String, _ recipe: Recipe, button: String,
        rating: Rating, tags: Set<Tag>, note: String, owner: Bool = true,
        needs: Needs = [], relaunches: Set<RelaunchedApp> = [], retired: String? = nil
    ) -> Setting {
        Setting(
            id: id, category: category, title: title, note: note, rating: rating, tags: tags,
            control: .action(button: button), storage: .recipe(recipe), suggested: nil,
            macDefault: nil, inOwnerSetup: owner, needs: needs, relaunches: relaunches, waitsForRestart: false, retired: retired
        )
    }
}
