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
        _ id: String, _ section: Section, _ title: String, _ storage: Storage,
        on: Value = .bool(true), off: Value = .bool(false), suggest suggestsOn: Bool,
        rating: Rating, tags: Set<Tag>, note: String, owner: Bool = true,
        needs: Needs = [], relaunches: Set<RelaunchedApp> = [], waits: Bool = false
    ) -> Setting {
        Setting(
            id: id, section: section, title: title, note: note, rating: rating, tags: tags,
            control: .toggle(on: on, off: off), storage: storage, suggested: suggestsOn ? on : off,
            inOwnerSetup: owner, needs: needs, relaunches: relaunches, waitsForRestart: waits
        )
    }

    static func choice(
        _ id: String, _ section: Section, _ title: String, _ storage: Storage,
        _ choices: [Choice], allowsOther: Bool = false, suggest: Value,
        rating: Rating, tags: Set<Tag>, note: String, owner: Bool = true,
        needs: Needs = [], relaunches: Set<RelaunchedApp> = [], waits: Bool = false
    ) -> Setting {
        Setting(
            id: id, section: section, title: title, note: note, rating: rating, tags: tags,
            control: .choice(choices, allowsOther: allowsOther), storage: storage, suggested: suggest,
            inOwnerSetup: owner, needs: needs, relaunches: relaunches, waitsForRestart: waits
        )
    }

    static func number(
        _ id: String, _ section: Section, _ title: String, _ storage: Storage,
        range: ClosedRange<Double>, step: Double, unit: NumberUnit, suggest: Value,
        rating: Rating, tags: Set<Tag>, note: String, owner: Bool = true,
        needs: Needs = [], relaunches: Set<RelaunchedApp> = []
    ) -> Setting {
        Setting(
            id: id, section: section, title: title, note: note, rating: rating, tags: tags,
            control: .number(range: range, step: step, unit: unit), storage: storage, suggested: suggest,
            inOwnerSetup: owner, needs: needs, relaunches: relaunches, waitsForRestart: false
        )
    }

    static func text(
        _ id: String, _ section: Section, _ title: String, _ storage: Storage,
        kind: TextKind, suggest: Value,
        rating: Rating, tags: Set<Tag>, note: String, owner: Bool = true,
        needs: Needs = [], relaunches: Set<RelaunchedApp> = []
    ) -> Setting {
        Setting(
            id: id, section: section, title: title, note: note, rating: rating, tags: tags,
            control: .text(kind), storage: storage, suggested: suggest,
            inOwnerSetup: owner, needs: needs, relaunches: relaunches, waitsForRestart: false
        )
    }

    static func action(
        _ id: String, _ section: Section, _ title: String, _ recipe: Recipe, button: String,
        rating: Rating, tags: Set<Tag>, note: String, owner: Bool = true,
        needs: Needs = [], relaunches: Set<RelaunchedApp> = []
    ) -> Setting {
        Setting(
            id: id, section: section, title: title, note: note, rating: rating, tags: tags,
            control: .action(button: button), storage: .recipe(recipe), suggested: nil,
            inOwnerSetup: owner, needs: needs, relaunches: relaunches, waitsForRestart: false
        )
    }
}
