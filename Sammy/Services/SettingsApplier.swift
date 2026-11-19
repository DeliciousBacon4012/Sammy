import Foundation

/// Changes settings, one setting at a time, and undoes them. Every change first copies what it
/// overwrites, and a change that fails partway puts back what it already did.
///
/// Settings that need an administrator password or wait for a restart aren't handled here.
nonisolated struct SettingsApplier: Sendable {
    var preferences: any PreferencesStore
    var files: any FileStore

    /// Whether this applier can change the setting at all.
    static func supports(_ setting: Setting) -> Bool {
        guard !setting.needsAdmin, !setting.waitsForRestart, !setting.needs.contains(.loginPassword) else { return false }
        if case .recipe(let recipe) = setting.storage { return recipe.isUserLevel }
        return true
    }

    /// Changes the setting and returns how to undo it.
    func apply(_ setting: Setting, to value: Value?) throws -> [Restore] {
        try perform(edits(for: setting, to: value))
    }

    /// What changing the setting does, step by step. `value` is in the control's stored form,
    /// and nil for an action.
    func edits(for setting: Setting, to value: Value?) throws -> [Edit] {
        guard Self.supports(setting) else { throw ApplyError.notSupportedYet }
        switch setting.storage {
        case .preference(let key):
            guard let value else { throw ApplyError.invalidValue }
            return [.set(key, try Self.storedForm(value, for: setting))]
        case .recipe(let recipe):
            return try recipeEdits(recipe, value)
        }
    }

    func undo(_ restores: [Restore]) throws {
        for restore in restores.reversed() {
            switch restore {
            case .preference(let key, let stored):
                try preferences.restore(stored, for: key)
            case .hidden(let path, let hidden):
                try files.setHidden(hidden, path: path)
            }
        }
    }

    private func perform(_ edits: [Edit]) throws -> [Restore] {
        var restores: [Restore] = []
        do {
            for edit in edits {
                switch edit {
                case .set(let key, let value):
                    restores.append(.preference(key, preferences.stored(for: key)))
                    try preferences.write(value, for: key)
                case .remove(let key):
                    restores.append(.preference(key, preferences.stored(for: key)))
                    try preferences.restore(nil, for: key)
                case .hide(let path, let hidden):
                    if let was = files.isHidden(path) { restores.append(.hidden(path: path, was)) }
                    try files.setHidden(hidden, path: path)
                case .createFolder(let path):
                    try files.createFolder(path)
                }
            }
        } catch {
            // All or nothing: a half-applied setting is worse than none.
            try? undo(restores)
            throw error
        }
        return restores
    }

    /// The value as the setting's key stores it: whole points as integers, seconds as decimals,
    /// and nothing outside the control's range or choices.
    static func storedForm(_ value: Value, for setting: Setting) throws -> Value {
        switch setting.control {
        case .toggle(let on, let off):
            guard value.matches(on) || value.matches(off) else { throw ApplyError.invalidValue }
            return value.matches(on) ? on : off
        case .choice(let choices, let allowsOther):
            if let choice = choices.first(where: { $0.value.matches(value) }) { return choice.value }
            guard allowsOther else { throw ApplyError.invalidValue }
            return value
        case .number(let range, _, let unit):
            guard let number = value.number, range.contains(number) else { throw ApplyError.invalidValue }
            return unit.isWhole ? .int(Int(number.rounded())) : .double(number)
        case .text:
            guard case .string(let text) = value, !text.trimmingCharacters(in: .whitespaces).isEmpty else { throw ApplyError.invalidValue }
            return .string(text)
        case .action:
            throw ApplyError.invalidValue
        }
    }

    // MARK: Recipes

    private func recipeEdits(_ recipe: Recipe, _ value: Value?) throws -> [Edit] {
        let on = value?.matches(.bool(true)) == true
        let trackpads = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
        switch recipe {
        case .dockClearApps:
            return [.set(user("com.apple.dock", "persistent-apps"), .strings([])), .set(user("com.apple.dock", "persistent-others"), .strings([]))]
        case .hotCornersOff:
            return ["tl", "tr", "bl", "br"].flatMap { corner in
                [.set(user("com.apple.dock", "wvous-\(corner)-corner"), .int(1)), .set(user("com.apple.dock", "wvous-\(corner)-modifier"), .int(0))]
            }
        case .expandedSaveDialog:
            return ["NSNavPanelExpandedStateForSaveMode", "NSNavPanelExpandedStateForSaveMode2"].map { .set(global($0), .bool(on)) }
        case .expandedPrintDialog:
            return ["PMPrintingExpandedStateForPrint", "PMPrintingExpandedStateForPrint2"].map { .set(global($0), .bool(on)) }
        case .finderNewWindowsHome:
            // PfAF is Recents, macOS's own choice.
            return on
                ? [.set(user("com.apple.finder", "NewWindowTarget"), .string("PfHm")), .set(user("com.apple.finder", "NewWindowTargetPath"), .string("file://\(files.homePath)/"))]
                : [.set(user("com.apple.finder", "NewWindowTarget"), .string("PfAF")), .remove(user("com.apple.finder", "NewWindowTargetPath"))]
        case .libraryFolderVisible:
            return [.hide(path: files.homePath + "/Library", !on)]
        case .controlCenterIcons:
            return SettingsReader.controlCenterItems.map { .set(host("com.apple.controlcenter", "NSStatusItem Visible \($0)"), .bool(on)) }
        case .clockDetails:
            let clock = "com.apple.menuextra.clock"
            return ["Show24Hour", "ShowSeconds", "ShowDayOfWeek"].map { .set(user(clock, $0), .bool(on)) }
                + [.set(user(clock, "ShowDate"), .int(on ? 1 : 0))]
        case .screenshotFolder:
            guard case .string(let typed)? = value else { throw ApplyError.invalidValue }
            let path = Self.expanded(typed, home: files.homePath)
            guard path.hasPrefix("/") else { throw ApplyError.invalidValue }
            return [.createFolder(path), .set(user("com.apple.screencapture", "location"), .string(path))]
        case .trackpadClickPressure:
            guard let pressure = value?.number, [0, 1, 2].contains(pressure) else { throw ApplyError.invalidValue }
            return trackpads.map { .set(user($0, "FirstClickThreshold"), .int(Int(pressure))) }
        case .tapToClick:
            return trackpads.map { .set(user($0, "Clicking"), .bool(on)) }
                + [.set(host(PreferenceKey.globalDomain, "com.apple.mouse.tapBehavior"), .int(on ? 1 : 0))]
        case .threeFingerDrag:
            return trackpads.map { .set(user($0, "TrackpadThreeFingerDrag"), .bool(on)) }
        case .siri:
            return [.set(user("com.apple.assistant.support", "Assistant Enabled"), .bool(on)), .set(user("com.apple.Siri", "VoiceTriggerUserEnabled"), .bool(on))]
        case .handoff:
            return ["ActivityAdvertisingAllowed", "ActivityReceivingAllowed"].map { .set(host("com.apple.coreservices.useractivityd", $0), .bool(on)) }
        case .safariDevelopMenu:
            return ["IncludeDevelopMenu", "WebKitDeveloperExtrasEnabledPreferenceKey", "com.apple.Safari.ContentPageGroupIdentifier.WebKit2DeveloperExtrasEnabled"]
                .map { .set(user("com.apple.Safari", $0), .bool(on)) }
        case .textEditUTF8:
            let keys = ["PlainTextEncoding", "PlainTextEncodingForWrite"].map { user("com.apple.TextEdit", $0) }
            return on ? keys.map { .set($0, .int(4)) } : keys.map { .remove($0) }
        case .activityMonitorSortsByCPU:
            let keys = (column: user("com.apple.ActivityMonitor", "SortColumn"), direction: user("com.apple.ActivityMonitor", "SortDirection"))
            return on ? [.set(keys.column, .string("CPUUsage")), .set(keys.direction, .int(0))] : [.remove(keys.column), .remove(keys.direction)]
        default:
            throw ApplyError.notSupportedYet
        }
    }

    private func user(_ domain: String, _ key: String) -> PreferenceKey { PreferenceKey(domain: domain, key: key, scope: .user) }
    private func global(_ key: String) -> PreferenceKey { user(PreferenceKey.globalDomain, key) }
    private func host(_ domain: String, _ key: String) -> PreferenceKey { PreferenceKey(domain: domain, key: key, scope: .currentHost) }

    static func expanded(_ path: String, home: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        if trimmed == "~" { return home }
        return trimmed.hasPrefix("~/") ? home + trimmed.dropFirst(1) : trimmed
    }
}

nonisolated extension Recipe {
    /// Recipes that change only the current user's preferences or files.
    var isUserLevel: Bool {
        switch self {
        case .dockClearApps, .hotCornersOff, .expandedSaveDialog, .expandedPrintDialog, .finderNewWindowsHome,
             .libraryFolderVisible, .controlCenterIcons, .clockDetails, .screenshotFolder, .trackpadClickPressure,
             .tapToClick, .threeFingerDrag, .siri, .handoff, .safariDevelopMenu, .textEditUTF8, .activityMonitorSortsByCPU:
            true
        default:
            false
        }
    }
}
