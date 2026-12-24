import XCTest
@testable import Sammy

final class CatalogTests: XCTestCase {
    private let all = Catalog.all

    /// Profiles and the undo history find settings by ID.
    func testIDsAreUniqueAndLookUp() {
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        for setting in all {
            XCTAssertEqual(Catalog.setting(setting.id), setting)
            XCTAssertTrue(setting.id.hasPrefix(setting.category.rawValue + "."), setting.id)
        }
    }

    /// Everything from the owner's setup script, about 130 settings, made it in.
    func testCoversTheSetupScript() {
        XCTAssertGreaterThanOrEqual(all.count, 130)
        XCTAssertGreaterThanOrEqual(all.filter(\.inOwnerSetup).count, 90)
    }

    /// The list shows categories in their order, with none empty.
    func testCategoriesAreInOrderAndFilled() {
        let order = all.map { Category.allCases.firstIndex(of: $0.category)! }
        XCTAssertEqual(order, order.sorted())
        XCTAssertEqual(Set(all.map(\.category)), Set(Category.allCases))
    }

    func testGroupsHoldEveryCategoryInOrder() {
        XCTAssertEqual(CategoryGroup.allCases.flatMap(\.categories), Category.allCases)
        XCTAssertTrue(CategoryGroup.allCases.allSatisfy { !$0.categories.isEmpty })
    }

    func testEverySettingIsDescribedAndTagged() {
        for setting in all {
            XCTAssertFalse(setting.title.isEmpty, setting.id)
            XCTAssertFalse(setting.title.hasSuffix("."), setting.id)
            XCTAssertTrue(setting.note.hasSuffix("."), "\(setting.id)'s note should be a sentence")
            XCTAssertFalse(setting.tags.isEmpty, setting.id)
        }
    }

    /// A suggestion has to be something the control can show.
    func testSuggestionsFitTheirControls() {
        for setting in all {
            switch setting.control {
            case .toggle(let on, let off):
                XCTAssertNotEqual(on, off, setting.id)
                XCTAssertTrue(Self.sameKind(on, off), "\(setting.id)'s on and off differ in type")
                XCTAssertTrue(setting.suggested == on || setting.suggested == off, setting.id)
            case .choice(let choices, let allowsOther):
                XCTAssertGreaterThanOrEqual(choices.count, 2, setting.id)
                XCTAssertEqual(Set(choices.map(\.value)).count, choices.count, setting.id)
                if !allowsOther {
                    XCTAssertTrue(choices.contains { $0.value == setting.suggested }, setting.id)
                }
            case .number(let range, let step, let unit):
                XCTAssertGreaterThan(step, 0, setting.id)
                switch setting.suggested {
                case .int(let value):
                    XCTAssertTrue(unit.isWhole, setting.id)
                    XCTAssertTrue(range.contains(Double(value)), setting.id)
                case .double(let value):
                    XCTAssertFalse(unit.isWhole, setting.id)
                    XCTAssertTrue(range.contains(value), setting.id)
                default:
                    XCTFail("\(setting.id) suggests a number of the wrong type")
                }
            case .text(let kind):
                // A message is the owner's own words, so Sammy suggests none.
                if kind == .message, setting.suggested == nil { continue }
                guard case .string(let text) = setting.suggested else {
                    return XCTFail("\(setting.id) suggests text of the wrong type")
                }
                XCTAssertFalse(text.isEmpty, setting.id)
            case .action:
                XCTAssertNil(setting.suggested, setting.id)
                guard case .recipe = setting.storage else { return XCTFail("\(setting.id) is an action without a recipe") }
            }
        }
    }

    /// System preferences files and the command recipes that need root ask for admin.
    func testAdminComesFromWhereTheSettingLives() {
        let admin = Set(all.filter(\.needsAdmin).map(\.id))
        XCTAssertTrue(admin.isSuperset(of: ["security.firewall", "security.guestUser", "network.computerName", "network.bonjour", "appleApps.deleteGarageBand"]))
        XCTAssertFalse(admin.contains("dock.autohide"))
        XCTAssertFalse(admin.contains("privacy.lockImmediately"), "macOS asks for the login password, not admin")
    }

    /// Safari's settings can only be read and written with Full Disk Access.
    func testSafariNeedsFullDiskAccess() {
        for setting in all where setting.category == .safari {
            XCTAssertTrue(setting.needs.contains(.fullDiskAccess), setting.id)
            XCTAssertTrue(setting.relaunches.contains(.safari), setting.id)
        }
    }

    /// So can those of the other apps macOS guards. Without the access, a write lands in a file
    /// the app never reads, and the setting looks changed but does nothing.
    func testGuardedAppsNeedFullDiskAccess() {
        let guarded = all.filter { $0.category == .textEdit || $0.id == "otherApps.messagesSubject" }
        XCTAssertEqual(guarded.count, 6)
        for setting in guarded {
            XCTAssertTrue(setting.needs.contains(.fullDiskAccess), setting.id)
        }
    }

    /// Two rows for one key would disagree with each other.
    func testNoTwoListedSettingsShareAKey() {
        var seen: [PreferenceKey: String] = [:]
        for setting in all where setting.retired == nil {
            guard case .preference(let key) = setting.storage else { continue }
            XCTAssertNil(seen[key], "\(setting.id) and \(seen[key] ?? "") both write \(key.key)")
            seen[key] = setting.id
        }
    }

    /// Anything that can break things waits for a restart instead of applying at once.
    func testRiskySettingsWaitForRestart() {
        for setting in all where setting.rating == .risky {
            XCTAssertTrue(setting.waitsForRestart, setting.id)
        }
        XCTAssertFalse(all.contains { $0.waitsForRestart && $0.control.isAction })
    }

    /// Deleting an app can't be taken back, so it says so.
    func testDeletingAppsCantBeUndone() {
        for setting in all {
            if case .recipe(.deleteApp) = setting.storage {
                XCTAssertTrue(setting.needs.contains(.cannotUndo), setting.id)
                XCTAssertFalse(setting.inOwnerSetup, setting.id)
            }
        }
    }

    /// A switch whose key was never written needs macOS's own value to show the right way.
    func testPreferenceSwitchesKnowMacOSDefault() {
        for setting in all {
            guard case .toggle(let on, let off) = setting.control, case .preference = setting.storage else { continue }
            guard let macDefault = setting.macDefault else { return XCTFail("\(setting.id) has no macOS default") }
            XCTAssertTrue(macDefault == on || macDefault == off, setting.id)
        }
    }

    private static func sameKind(_ a: Value, _ b: Value) -> Bool {
        switch (a, b) {
        case (.bool, .bool), (.int, .int), (.double, .double), (.string, .string), (.strings, .strings): true
        default: false
        }
    }
}

private extension Control {
    var isAction: Bool {
        if case .action = self { true } else { false }
    }
}
