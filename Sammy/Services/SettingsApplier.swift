import Foundation

/// Changes settings, one setting at a time, and undoes them. Every change first copies what it
/// overwrites, and a change that fails partway puts back what it already did.
///
/// Settings that need an administrator password become `AdminCommand`s, run in a batch by an
/// `AdminRunning`. Settings that wait for a restart aren't handled yet.
nonisolated struct SettingsApplier: Sendable {
    var preferences: any PreferencesStore
    var files: any FileStore
    /// For reading the state an admin change will replace, like the current computer name.
    var commands: any CommandRunning

    nonisolated enum Support: Equatable {
        /// Changed at once, with no password.
        case direct
        /// Changed in a batch, after an administrator password.
        case admin
        /// Not yet: the login password.
        case later
    }

    /// How a setting is changed. Whether it waits for a restart is separate: `waitsForRestart`.
    static func support(for setting: Setting) -> Support {
        if setting.needs.contains(.loginPassword) { return .later }
        switch setting.storage {
        case .preference(let key):
            return key.scope == .system ? .admin : .direct
        case .recipe(let recipe):
            if recipe.isUserLevel { return .direct }
            return recipe.adminRecipe ? .admin : .later
        }
    }

    /// Whether this applier changes the setting directly, with no password.
    static func supports(_ setting: Setting) -> Bool {
        support(for: setting) == .direct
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

    /// Puts back the restores that need no password. Admin restores go to an `AdminRunning`.
    func undo(_ restores: [Restore]) throws {
        for restore in restores.reversed() {
            switch restore {
            case .preference(let key, let stored):
                try preferences.restore(stored, for: key)
            case .hidden(let path, let hidden):
                try files.setHidden(hidden, path: path)
            case .admin:
                continue
            }
        }
    }

    // MARK: Admin changes

    /// What an admin setting runs as root, and how to put it back. Read before anything changes,
    /// so the undo holds the state it replaces. Deleting an app has no way back.
    func adminPlan(for setting: Setting, to value: Value?) async throws -> (commands: [AdminCommand], undo: [AdminCommand]) {
        guard Self.support(for: setting) == .admin else { throw ApplyError.notSupportedYet }
        let on = value?.matches(.bool(true)) == true
        switch setting.storage {
        case .preference(let key):
            guard let value else { throw ApplyError.invalidValue }
            var stored: Value? = try Self.storedForm(value, for: setting)
            // An empty message is no message: the key goes, as System Settings does it.
            if case .text(.message) = setting.control, stored == .string("") { stored = nil }
            return ([.systemDefault(path: key.domain, key: key.key, value: stored)],
                    [.systemDefault(path: key.domain, key: key.key, value: preferences.value(for: key))])
        case .recipe(let recipe):
            switch recipe {
            case .firewall:
                let was = await state(.socketfilterfw, ["--getglobalstate"], SettingsReader.firewallIsOn)
                return ([.firewall(on)], [.firewall(was)])
            case .stealthMode:
                let was = await state(.socketfilterfw, ["--getstealthmode"], SettingsReader.stealthModeIsOn)
                return ([.stealthMode(on)], [.stealthMode(was)])
            case .wakeForNetwork:
                let was = await state(.pmset, ["-g"], SettingsReader.wakesForNetwork)
                return ([.wakeForNetwork(on)], [.wakeForNetwork(was)])
            case .remoteLogin:
                let was = await state(.launchctl, ["print-disabled", "system"], SettingsReader.remoteLoginIsOn)
                return ([.remoteLogin(on)], [.remoteLogin(was)])
            case .startupChime:
                guard let output = await commands.run(.nvram, ["StartupMute"]) else { throw ApplyError.couldNotWrite("NVRAM") }
                return ([.startupMute(!on)], [.startupMute(SettingsReader.isStartupMuted(output))])
            case .autoSecurityUpdates:
                return systemKeys("/Library/Preferences/com.apple.SoftwareUpdate", ["AutomaticCheckEnabled", "CriticalUpdateInstall", "ConfigDataInstall"], on: on)
            case .shareAnalytics:
                return systemKeys("/Library/Application Support/CrashReporter/DiagnosticMessagesHistory", ["AutoSubmit", "ThirdPartyDataSubmit"], on: on)
            case .computerName:
                guard case .string(let typed)? = value else { throw ApplyError.invalidValue }
                let name = typed.trimmingCharacters(in: .whitespaces)
                let local = AdminCommand.localHostName(from: name)
                guard !name.isEmpty, name.count <= 63, !local.isEmpty,
                      name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
                else { throw ApplyError.invalidValue }
                guard let oldName = await text(.scutil, ["--get", "ComputerName"]),
                      let oldLocal = await text(.scutil, ["--get", "LocalHostName"])
                else { throw ApplyError.couldNotWrite("the computer name") }
                return ([.computerName(name, localHostName: local)], [.computerName(oldName, localHostName: oldLocal)])
            case .deleteApp(let app):
                return ([.deleteApp(app)], [])
            case .disableAutoLogin:
                return ([.disableAutoLogin], [])
            case .gatekeeper:
                let was = await state(.spctl, ["--status"], SettingsReader.gatekeeperIsOn)
                return ([.gatekeeper(on)], [.gatekeeper(was)])
            case .power(let power):
                let was = await state(.pmset, ["-g"]) { SettingsReader.powerSwitch(power, in: $0) }
                return ([.power(power, on)], [.power(power, was)])
            case .firewallBlockAll:
                let was = await state(.socketfilterfw, ["--getblockall"], SettingsReader.blocksAllIncoming)
                return ([.firewallBlockAll(on)], [.firewallBlockAll(was)])
            case .sharingService(let service):
                let was = await state(.launchctl, ["print", "system/\(service.label)"], SettingsReader.isLoaded)
                return ([.sharingService(service, on)], [.sharingService(service, was)])
            case .remoteAppleEvents:
                let was = await state(.launchctl, ["print", "system/com.apple.AEServer"], SettingsReader.isLoaded)
                return ([.remoteAppleEvents(on)], [.remoteAppleEvents(was)])
            case .printerSharing:
                let was = await state(.cupsctl, [], SettingsReader.sharesPrinters)
                return ([.printerSharing(on)], [.printerSharing(was)])
            case .contentCaching:
                let was = await state(.assetCacheManager, ["isActivated"], SettingsReader.cachesContent)
                return ([.contentCaching(on)], [.contentCaching(was)])
            case .wifiDNS:
                guard case .strings(let servers)? = value, servers.allSatisfy(AdminCommand.isAddress) else { throw ApplyError.invalidValue }
                guard let output = await commands.run(.networksetup, ["-getdnsservers", "Wi-Fi"]),
                      let current = SettingsReader.dnsServers(output)
                else { throw ApplyError.couldNotWrite("Wi-Fi") }
                return ([.wifiDNS(servers)], [.wifiDNS(current)])
            default:
                throw ApplyError.notSupportedYet
            }
        }
    }

    /// Several system keys switched together; each goes back to what it was, or away if unset.
    private func systemKeys(_ path: String, _ keys: [String], on: Bool) -> (commands: [AdminCommand], undo: [AdminCommand]) {
        let commands = keys.map { AdminCommand.systemDefault(path: path, key: $0, value: .bool(on)) }
        let undo = keys.map { AdminCommand.systemDefault(path: path, key: $0, value: preferences.value(for: PreferenceKey(domain: path, key: $0, scope: .system))) }
        return (commands, undo)
    }

    /// A switch's state from a status command. Unreadable counts as off, since undo then turns it off.
    private func state(_ tool: Tool, _ arguments: [String], _ parse: (CommandOutput) -> Bool?) async -> Bool {
        guard let output = await commands.run(tool, arguments) else { return false }
        return parse(output) ?? false
    }

    private func text(_ tool: Tool, _ arguments: [String]) async -> String? {
        guard let output = await commands.run(tool, arguments), output.status == 0 else { return nil }
        let text = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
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
        case .text(.message):
            // One line for the lock screen; empty is allowed and removes it.
            guard case .string(let text) = value, text.count <= 300,
                  text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
            else { throw ApplyError.invalidValue }
            return .string(text.trimmingCharacters(in: .whitespaces))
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
            // The same places System Settings changes. Three-finger swipes make way, as they do
            // there: left on, they claim the gesture and macOS drops the drag. 2 is on for a swipe.
            let swipe = Value.int(on ? 0 : 2)
            return trackpads.flatMap { [
                .set(user($0, "TrackpadThreeFingerDrag"), .bool(on)),
                .set(user($0, "TrackpadThreeFingerHorizSwipeGesture"), swipe),
                .set(user($0, "TrackpadThreeFingerVertSwipeGesture"), swipe),
            ] } + [
                .set(host(PreferenceKey.globalDomain, "com.apple.trackpad.threeFingerDragGesture"), .int(on ? 1 : 0)),
                .set(host(PreferenceKey.globalDomain, "com.apple.trackpad.threeFingerHorizSwipeGesture"), swipe),
                .set(host(PreferenceKey.globalDomain, "com.apple.trackpad.threeFingerVertSwipeGesture"), swipe),
            ]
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
        case .mediaSharing:
            return ["home-sharing-enabled", "public-sharing-enabled", "photo-sharing-enabled"].map { .set(user("com.apple.amp.mediasharingd", $0), .bool(on)) }
        case .openSettings:
            return []
        case .mouseAcceleration:
            // Back on at macOS's middle speed; undo restores the exact speed from before.
            return [.set(global("com.apple.mouse.scaling"), .double(on ? 0.875 : -1))]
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
    /// Recipes Sammy runs as root after an administrator password.
    var adminRecipe: Bool {
        switch self {
        case .firewall, .stealthMode, .wakeForNetwork, .remoteLogin, .startupChime, .autoSecurityUpdates,
             .shareAnalytics, .computerName, .deleteApp, .gatekeeper, .wifiDNS, .firewallBlockAll,
             .sharingService, .remoteAppleEvents, .printerSharing, .contentCaching, .power, .disableAutoLogin:
            true
        default:
            false
        }
    }

    /// Recipes that change only the current user's preferences or files.
    var isUserLevel: Bool {
        switch self {
        case .dockClearApps, .hotCornersOff, .expandedSaveDialog, .expandedPrintDialog, .finderNewWindowsHome,
             .libraryFolderVisible, .controlCenterIcons, .clockDetails, .screenshotFolder, .trackpadClickPressure,
             .tapToClick, .threeFingerDrag, .siri, .handoff, .safariDevelopMenu, .textEditUTF8, .activityMonitorSortsByCPU,
             .mediaSharing, .openSettings, .mouseAcceleration:
            true
        default:
            false
        }
    }
}
