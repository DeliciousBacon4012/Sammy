import AppKit
import Observation
import OSLog

/// The settings list's state: what each setting reads as, and what the search and Filter menu
/// leave showing. The filters are preferences, so they're kept between launches.
@Observable
final class SettingsModel {
    /// The sidebar's choices.
    enum SidebarItem: Hashable {
        /// One scan for everything Clean Up and Protection look at.
        case smartCare
        /// Every setting in one file, for after a wipe.
        case setUp
        case all
        /// A few categories together, like System Settings' groups of panes.
        case group(CategoryGroup)
        case category(Category)
        /// Installed apps, to see what takes space and remove apps cleanly.
        case apps
        /// What deleted apps left behind.
        case orphans
        /// Build products, caches, and downloaded packages developer tools keep.
        case developer
        /// What apps added to macOS: audio plug-ins, Quick Look, screen savers, Safari extensions.
        case plugins
        /// What installer packages put on the Mac, and their receipts.
        case packages
        case diskMap
        case icloud
        case backups
        case photos
        case updates
        /// How the Mac shows itself on a network: its hardware addresses.
        case network
        /// The Wi-Fi networks this Mac has saved.
        case wifiNetworks
        /// Whether the camera or a microphone is on, and alerts when they turn on.
        case media
        /// Programs waiting for connections from the network.
        case listening
        /// Locking up the Mac in one step.
        case lockDown
        /// Records of what was done: downloads, Finder's recent places, the clipboard.
        case traces
        /// What opens at login or runs in the background.
        case startup
        /// Which apps have which privacy permissions.
        case permissions
        /// Smaller copies of videos.
        case compress
        /// Copies without location, device, and author.
        case scrub
        /// Copies with faces and private text covered.
        case blur
        case transcribe
        case translate
        case searchable
        case cutOut
        /// What breaks one of the fixed security rules.
        case suspicious
        /// Files checked against Apple's XProtect rules.
        case malwareScan
        case processes
        case verify
        /// Caches, logs, and used installers.
        case systemJunk
        /// The biggest files, at home or on the whole disk.
        case largeFiles
        /// Files with the same bytes.
        case duplicates
        /// macOS's own upkeep tools.
        case maintenance

        /// A tool rather than a list of settings.
        var isTool: Bool { [.smartCare, .setUp, .apps, .orphans, .developer, .plugins, .packages, .network, .wifiNetworks, .media, .listening, .lockDown, .traces, .startup, .permissions, .compress, .scrub, .blur, .transcribe, .translate, .searchable, .cutOut, .suspicious, .malwareScan, .processes, .verify, .diskMap, .icloud, .backups, .photos, .updates, .systemJunk, .largeFiles, .duplicates, .maintenance].contains(self) }
    }

    /// Which settings to show by their state on this Mac.
    enum Show: String, CaseIterable, Identifiable {
        case everything
        /// Changed from macOS's own value.
        case changed
        /// Not set the way Sammy suggests.
        case notSuggested

        var id: String { rawValue }

        var title: String {
            switch self {
            case .everything: String(localized: "All Settings")
            case .changed: String(localized: "Changed from macOS Default")
            case .notSuggested: String(localized: "Not Set as Suggested")
            }
        }
    }

    private(set) var readings: [String: Reading] = [:]
    private(set) var isReading = false
    /// Every change made, oldest first, kept across launches.
    private(set) var history: [HistoryEntry] = []
    /// Regular apps that pick up a change only once they're reopened.
    private(set) var appsToReopen: [RelaunchedApp] = []
    /// Admin changes waiting for the administrator password, in the order they were made.
    private(set) var pendingAdmin: [PendingChange] = [] {
        didSet { if pendingAdmin != oldValue { saveWaiting() } }
    }
    /// Changes that can break things, waiting to be applied right before a restart.
    private(set) var restartQueue: [PendingChange] = [] {
        didSet { if restartQueue != oldValue { saveWaiting() } }
    }
    /// Settings that aren't what Sammy set them to anymore, and the value to set again.
    private(set) var changedSince: [ProposedChange] = []
    private(set) var isApplyingAdmin = false
    /// A batch of changes shown in a sheet before any of them is made.
    var review: BatchReview?
    /// The File menu asked to save or open a profile; the window shows the panel.
    var isSavingProfile = false
    var isOpeningProfile = false
    /// Why a profile couldn't be opened, or that it had nothing to change.
    var profileNotice: ProfileNotice?
    var errorMessage: String?
    let isDryRun: Bool
    /// Settings macOS changed back right after Sammy set them: this macOS may not support them.
    private(set) var notKept: Set<String> = []
    var searchText = ""
    var selection: SidebarItem = .all

    /// Show only settings with any of these tags. Empty shows every tag.
    var selectedTags: Set<Tag> {
        didSet { defaults.set(selectedTags.map(\.rawValue).sorted(), forKey: Keys.tags) }
    }
    /// Show only these ratings. Empty shows every rating.
    var selectedRatings: Set<Rating> {
        didSet { defaults.set(selectedRatings.map(\.rawValue).sorted(), forKey: Keys.ratings) }
    }
    var show: Show {
        didSet { defaults.set(show.rawValue, forKey: Keys.show) }
    }

    @ObservationIgnored private var services: SammyServices
    @ObservationIgnored private let defaults: UserDefaults
    /// Every setting, retired ones included, so History can still undo them.
    @ObservationIgnored private let catalog: [Setting]
    /// The settings the list shows: the ones this macOS still reads.
    @ObservationIgnored private let listed: [Setting]
    /// How long after a change to read it back, once the Dock or Finder has restarted.
    @ObservationIgnored var verifyDelay: Duration = .seconds(2)
    @ObservationIgnored private var hasLoadedLists = false
    @ObservationIgnored private let waitingSaver: ListSaver<PendingChange>
    @ObservationIgnored private var pendingRelaunch: Set<RelaunchedApp> = []
    @ObservationIgnored private var relaunchTask: Task<Void, Never>?

    private enum Keys {
        static let tags = "filter.tags"
        static let ratings = "filter.ratings"
        static let show = "filter.show"
        /// Changes, by ID, the user chose not to apply again.
        static let leftAsIs = "history.leftAsIs"
    }

    init(services: SammyServices, defaults: UserDefaults = .standard, catalog: [Setting] = Catalog.all) {
        self.services = services
        waitingSaver = ListSaver(services.waiting)
        isDryRun = services.isDryRun
        self.defaults = defaults
        self.catalog = catalog
        listed = catalog.filter { $0.retired == nil }
        selectedTags = Set((defaults.stringArray(forKey: Keys.tags) ?? []).compactMap(Tag.init(rawValue:)))
        selectedRatings = Set((defaults.stringArray(forKey: Keys.ratings) ?? []).compactMap(Rating.init(rawValue:)))
        show = defaults.string(forKey: Keys.show).flatMap(Show.init(rawValue:)) ?? .everything
    }

    /// Reads every setting again, for when something may have changed it outside Sammy.
    func refresh() async {
        guard !isReading else { return }
        isReading = true
        var waiting: [PendingChange]?
        if !hasLoadedLists {
            hasLoadedLists = true
            history = await services.history.load()
            waiting = await services.waiting.load()
        }
        if let check = services.checkFullDiskAccess { services.reader.hasFullDiskAccess = check() }
        let reader = services.reader
        async let status = reader.readSystemStatus()
        readings = await reader.readAll(catalog)
        systemStatus = await status
        if let waiting {
            bringBack(waiting)
            findChangedSince()
        }
        dropWhatsDone()
        isReading = false
    }

    // MARK: After quitting or a restart

    /// Holds the changes that were waiting when Sammy last quit or the Mac restarted.
    private func bringBack(_ waiting: [PendingChange]) {
        for change in waiting {
            guard let setting = listed.first(where: { $0.id == change.settingID }) else { continue }
            if setting.waitsForRestart {
                Self.hold(setting, change.value, in: &restartQueue, current: readings[setting.id])
            } else if SettingsApplier.support(for: setting) == .admin {
                Self.hold(setting, change.value, in: &pendingAdmin, current: readings[setting.id])
            }
        }
    }

    /// Lists every setting that lost the value Sammy gave it: macOS, an update, or the user in
    /// System Settings changed it. Looked for once each launch, so it catches what a restart
    /// undid without questioning every change made elsewhere while Sammy is open.
    private func findChangedSince() {
        let leftAsIs = Set(defaults.stringArray(forKey: Keys.leftAsIs) ?? [])
        changedSince = listed.compactMap { setting in
            guard let entry = history.last(where: { $0.settingID == setting.id }), let value = entry.value,
                  !leftAsIs.contains(entry.id.uuidString), pending(for: setting) == nil, queued(for: setting) == nil,
                  let reading = readings[setting.id], Self.holds(reading, value) == false
            else { return nil }
            return ProposedChange(setting: setting, value: value)
        }
        if !changedSince.isEmpty {
            Log.apply.info("Changed since Sammy set them: \(self.changedSince.map(\.id).joined(separator: ", "), privacy: .public)")
        }
    }

    /// Whether a setting still has `value`, or nil when it can't be read.
    private static func holds(_ reading: Reading, _ value: Value) -> Bool? {
        switch reading {
        case .value(let now, _): plain(now).matches(plain(value))
        case .notSet: plain(value) == .string("")
        case .action, .unknown: nil
        }
    }

    /// Text as macOS keeps it: no spaces around it, and a path's ~ spelled out.
    private static func plain(_ value: Value) -> Value {
        guard case .string(let text) = value else { return value }
        return .string(SettingsApplier.expanded(text, home: NSHomeDirectory()))
    }

    /// Lets go of anything the Mac already has, like a firewall turned on in System Settings.
    private func dropWhatsDone() {
        func isDone(_ change: PendingChange) -> Bool {
            switch (readings[change.settingID], change.value) {
            case (.value(let now, _), let value?): now.matches(value)
            case (.action(let done), nil): done
            default: false
            }
        }
        pendingAdmin.removeAll(where: isDone)
        restartQueue.removeAll(where: isDone)
        changedSince.removeAll { change in readings[change.id].flatMap { Self.holds($0, change.value) } == true }
    }

    /// Opens the review sheet with everything that changed since Sammy set it, all ticked.
    func reviewChangedSince() {
        guard !changedSince.isEmpty else { return }
        review = BatchReview(
            title: String(localized: "Apply Again"),
            message: String(localized: "macOS, an update, or System Settings changed these after Sammy set them. Untick any you want to keep as they are now."),
            changes: changedSince,
            chosen: Set(changedSince.map(\.id))
        )
    }

    /// Leaves those settings as they are now, and doesn't bring them up again.
    func leaveAsIs() {
        let latest = changedSince.compactMap { change in history.last { $0.settingID == change.id }?.id.uuidString }
        let known = Set(history.map(\.id.uuidString))
        defaults.set((defaults.stringArray(forKey: Keys.leftAsIs) ?? []).filter(known.contains) + latest, forKey: Keys.leftAsIs)
        changedSince = []
    }

    private func saveWaiting() {
        waitingSaver.save(pendingAdmin + restartQueue)
    }

    /// Returns once every waiting change is on disk.
    func finishSaving() async {
        await waitingSaver.finish()
    }

    /// The setting was just set or put back, so nothing from before counts.
    private func clearMarks(on setting: Setting) {
        notKept.remove(setting.id)
        changedSince.removeAll { $0.id == setting.id }
    }

    // MARK: Status bar

    /// FileVault, System Integrity Protection, and the account type, from the last read.
    private(set) var systemStatus = SystemStatus()

    /// Whether a protection is on, or for the account whether it's an administrator. Nil until read.
    func status(of item: StatusItem) -> Bool? {
        switch item {
        case .fileVault: systemStatus.fileVault
        case .integrityProtection: systemStatus.integrityProtection
        case .gatekeeper, .firewall:
            if case .value(.bool(let isOn), _) = item.settingID.flatMap({ readings[$0] }) { isOn } else { nil }
        case .fullDiskAccess: hasRead ? services.reader.hasFullDiskAccess : nil
        case .account: systemStatus.isAdministrator
        }
    }

    /// Shows a setting in the list: its category, filters cleared, searched by its name so it's
    /// on top. (Scrolling to it instead left it under the bars at the bottom: on the Mac, a list
    /// scrolls only until a row shows, ignoring the bars.)
    func reveal(_ settingID: String) {
        guard let setting = Catalog.setting(settingID) else { return }
        selection = .category(setting.category)
        showEverything()
        searchText = setting.title
    }

    /// Settings Sammy can't read or change until it has Full Disk Access.
    var needingFullDiskAccess: [Setting] {
        listed.filter { readings[$0.id] == .unknown(.needsFullDiskAccess) }
    }

    /// The Full Disk Access note was put away until Sammy quits.
    var hidesFullDiskAccessNote = false

    // MARK: Changing settings

    /// Why a setting can't be changed right now, or nil when it can.
    func blocker(for setting: Setting) -> String? {
        if case .unknown(.needsFullDiskAccess) = readings[setting.id] {
            return String(localized: "Sammy needs Full Disk Access to change this.")
        }
        if setting.needs.contains(.fullDiskAccess), !services.reader.hasFullDiskAccess {
            return String(localized: "Sammy needs Full Disk Access to change this.")
        }
        if setting.needs.contains(.loginPassword) {
            return String(localized: "Needs your login password, which Sammy doesn't ask for yet.")
        }
        guard SettingsApplier.support(for: setting) != .later else { return String(localized: "Sammy can't change this yet.") }
        switch readings[setting.id] {
        case nil: return String(localized: "Still reading this setting.")
        case .unknown(.neverOpened(let app)): return String(localized: "Open \(app.rawValue) once first, so macOS makes the place its settings live.")
        case .unknown: return String(localized: "Sammy couldn't read this setting.")
        default: return nil
        }
    }

    /// Changes a setting, records how to undo it, and restarts what needs restarting. `value` is
    /// in the control's stored form, or nil for an action.
    func change(_ setting: Setting, to value: Value?, undoManager: UndoManager?) async {
        guard blocker(for: setting) == nil else { return }
        if case .recipe(.openSettings(let pane)) = setting.storage {
            if !isDryRun, let url = pane.url { NSWorkspace.shared.open(url) }
            return
        }
        if setting.waitsForRestart {
            Self.hold(setting, value, in: &restartQueue, current: readings[setting.id])
            return
        }
        if SettingsApplier.support(for: setting) == .admin {
            Self.hold(setting, value, in: &pendingAdmin, current: readings[setting.id])
            return
        }
        do {
            try await applyDirectly(setting, to: value, undoManager: undoManager)
            await services.history.save(history)
        } catch {
            Log.apply.error("Couldn't change \(setting.id, privacy: .public): \(error.logCode, privacy: .public)")
            errorMessage = error.localizedDescription
        }
    }

    /// Changes a setting that needs no password, and records it. The caller saves the history.
    private func applyDirectly(_ setting: Setting, to value: Value?, undoManager: UndoManager?) async throws {
        let applier = services.applier
        let restores = try await Task.detached { try applier.apply(setting, to: value) }.value
        let entry = HistoryEntry(settingID: setting.id, value: value, summary: Self.summary(of: value, for: setting), restores: restores)
        history.append(entry)
        registerUndo(of: entry, setting: setting, undoManager: undoManager)
        clearMarks(on: setting)
        await reread(setting)
        scheduleRelaunch(setting.relaunches)
        if let value { scheduleCheck(setting, wrote: value) }
    }

    /// Reads a change back once its app has restarted. Some keys are rewritten by the app that
    /// owns them on a macOS that no longer supports them, which is how this notices.
    private func scheduleCheck(_ setting: Setting, wrote value: Value) {
        Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: verifyDelay)
            let reading = await services.reader.reading(of: setting)
            // A newer change replaced this one; that change checks itself.
            guard history.last(where: { $0.settingID == setting.id })?.value == value else { return }
            readings[setting.id] = reading
            if let read = reading.value, !read.matches(value) {
                notKept.insert(setting.id)
                Log.apply.info("\(setting.id, privacy: .public) didn't keep its new value")
            }
        }
    }

    /// Puts back what a change overwrote. Only a setting's latest change can be undone; an admin
    /// change asks for the administrator password again.
    func undo(_ entry: HistoryEntry, undoManager: UndoManager? = nil) async {
        guard canUndo(entry), let setting = catalog.first(where: { $0.id == entry.settingID }) else { return }
        let applier = services.applier
        do {
            let adminSteps = Self.adminCommands(in: entry)
            if !adminSteps.isEmpty {
                let prompt = String(localized: "Sammy needs an administrator password to undo “\(setting.title)”.")
                guard try await services.admin.run([adminSteps], prompt: prompt).first == true else {
                    errorMessage = String(localized: "“\(setting.title)” couldn't be put back.")
                    return
                }
            }
            try await Task.detached { try applier.undo(entry.restores) }.value
            history.removeAll { $0.id == entry.id }
            clearMarks(on: setting)
            await services.history.save(history)
            // Redo applies the same change again, copying what it overwrites afresh.
            undoManager?.registerUndo(withTarget: self) { model in
                Task { @MainActor in await model.change(setting, to: entry.value, undoManager: undoManager) }
            }
            undoManager?.setActionName(setting.title)
            await reread(setting)
            scheduleRelaunch(setting.relaunches)
        } catch AdminError.canceled {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Undoes every change, newest first, which puts each setting back as it was before Sammy
    /// touched it. All the admin ones share one administrator password. Deleted apps stay listed.
    func undoAll() async {
        let applier = services.applier
        let newestFirst = history.reversed().filter { !$0.restores.isEmpty }
        var undone: Set<UUID> = []
        var relaunches: Set<RelaunchedApp> = []

        let admin = newestFirst.filter { !Self.adminCommands(in: $0).isEmpty }
        if !admin.isEmpty {
            let prompt = admin.count == 1
                ? String(localized: "Sammy needs an administrator password to undo 1 change.")
                : String(localized: "Sammy needs an administrator password to undo \(admin.count) changes.")
            do {
                let results = try await services.admin.run(admin.map(Self.adminCommands), prompt: prompt)
                for (entry, worked) in zip(admin, results) where worked { undone.insert(entry.id) }
            } catch AdminError.canceled {
                // Left in the history, to undo later.
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        for entry in newestFirst where Self.adminCommands(in: entry).isEmpty {
            do {
                try await Task.detached { try applier.undo(entry.restores) }.value
                undone.insert(entry.id)
                relaunches.formUnion(catalog.first { $0.id == entry.settingID }?.relaunches ?? [])
            } catch {
                errorMessage = error.localizedDescription
                break
            }
        }
        history.removeAll { undone.contains($0.id) }
        changedSince = []
        await services.history.save(history)
        await refresh()
        scheduleRelaunch(relaunches)
    }

    /// Each setting's latest change, the only one of its changes that can be undone. Deleting
    /// an app has nothing to undo.
    func canUndo(_ entry: HistoryEntry) -> Bool {
        !entry.restores.isEmpty && history.last { $0.settingID == entry.settingID }?.id == entry.id
    }

    // MARK: Admin changes

    /// One admin change waiting for the password.
    nonisolated struct PendingChange: Hashable, Identifiable, Codable, Sendable {
        let settingID: String
        /// In the control's stored form; nil for an action.
        let value: Value?
        var id: String { settingID }
    }

    /// The settings those changes are for, by name.
    func titles(of changes: [PendingChange]) -> String {
        changes.compactMap { setting($0.settingID)?.title }.formatted(.list(type: .and))
    }

    func pending(for setting: Setting) -> PendingChange? {
        pendingAdmin.first { $0.settingID == setting.id }
    }

    func queued(for setting: Setting) -> PendingChange? {
        restartQueue.first { $0.settingID == setting.id }
    }

    /// Holds a change for later. Setting it back to what the Mac has drops it.
    private static func hold(_ setting: Setting, _ value: Value?, in list: inout [PendingChange], current: Reading?) {
        list.removeAll { $0.settingID == setting.id }
        if let value, let current = current?.value, current.matches(value) { return }
        list.append(PendingChange(settingID: setting.id, value: value))
    }

    func discardPending() {
        pendingAdmin = []
    }

    func discardRestartQueue() {
        restartQueue = []
    }

    /// Applies every pending admin change after one administrator password, and records how to
    /// undo each. Changes that fail stay pending, with a message.
    func applyPending(undoManager: UndoManager?) async {
        guard !pendingAdmin.isEmpty, !isApplyingAdmin else { return }
        isApplyingAdmin = true
        defer { isApplyingAdmin = false }
        guard let result = await runAdmin(pendingAdmin, undoManager: undoManager, prompt: { count, title in
            count == 1
                ? String(localized: "Sammy needs an administrator password to change “\(title)”.")
                : String(localized: "Sammy needs an administrator password to change \(count) settings.")
        }) else { return }
        pendingAdmin.removeAll { result.worked.contains($0.settingID) }
        await services.history.save(history)
        if !result.failed.isEmpty {
            errorMessage = String(localized: "Couldn't change: \(result.failed.joined(separator: ", ")).")
        }
    }

    /// Applies the restart queue, then restarts the Mac so everything starts fresh with it. The
    /// admin ones share one password. If the password is refused or anything fails, the Mac
    /// doesn't restart.
    func restartAndApply(undoManager: UndoManager?) async {
        guard !restartQueue.isEmpty, !isApplyingAdmin else { return }
        isApplyingAdmin = true
        defer { isApplyingAdmin = false }
        var failed: [String] = []

        let admin = restartQueue.filter { change in setting(change.settingID).map { SettingsApplier.support(for: $0) == .admin } ?? false }
        if !admin.isEmpty {
            guard let result = await runAdmin(admin, undoManager: undoManager, prompt: { count, title in
                count == 1
                    ? String(localized: "Sammy needs an administrator password to change “\(title)” and restart.")
                    : String(localized: "Sammy needs an administrator password to change \(count) settings and restart.")
            }) else { return }
            restartQueue.removeAll { result.worked.contains($0.settingID) }
            failed += result.failed
        }
        for change in restartQueue {
            guard let setting = setting(change.settingID), SettingsApplier.support(for: setting) == .direct else { continue }
            do {
                try await applyDirectly(setting, to: change.value, undoManager: undoManager)
                restartQueue.removeAll { $0.settingID == change.settingID }
            } catch {
                failed.append(setting.title)
            }
        }
        await services.history.save(history)
        await finishSaving()

        guard failed.isEmpty else {
            errorMessage = String(localized: "Couldn't change: \(failed.joined(separator: ", ")). Sammy didn't restart the Mac.")
            return
        }
        if await !services.restarter.restart() {
            errorMessage = String(localized: "The changes are made. Restart your Mac from the Apple menu to finish.")
        }
    }

    private func setting(_ id: String) -> Setting? {
        catalog.first { $0.id == id }
    }

    /// Runs admin changes after one password and records each that worked. Nil when the password
    /// was refused or the batch couldn't run, with nothing changed.
    private func runAdmin(
        _ changes: [PendingChange], undoManager: UndoManager?, prompt: (Int, String) -> String
    ) async -> (worked: Set<String>, failed: [String])? {
        var plans: [(change: PendingChange, setting: Setting, commands: [AdminCommand], undo: [AdminCommand])] = []
        var failed: [String] = []
        for change in changes {
            guard let setting = catalog.first(where: { $0.id == change.settingID }) else { continue }
            do {
                let plan = try await services.applier.adminPlan(for: setting, to: change.value)
                plans.append((change, setting, plan.commands, plan.undo))
            } catch {
                failed.append(setting.title)
            }
        }
        guard !plans.isEmpty else { return ([], failed) }

        let results: [Bool]
        do {
            results = try await services.admin.run(plans.map(\.commands), prompt: prompt(plans.count, plans[0].setting.title))
        } catch AdminError.canceled {
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }

        var worked: Set<String> = []
        for (plan, didWork) in zip(plans, results) {
            guard didWork else {
                failed.append(plan.setting.title)
                continue
            }
            worked.insert(plan.change.settingID)
            let entry = HistoryEntry(
                settingID: plan.setting.id, value: plan.change.value,
                summary: Self.summary(of: plan.change.value, for: plan.setting),
                restores: plan.undo.map(Restore.admin)
            )
            history.append(entry)
            registerUndo(of: entry, setting: plan.setting, undoManager: undoManager)
            clearMarks(on: plan.setting)
            // Shown at once; a dry run never changes the Mac, so reading it again would undo the view.
            readings[plan.setting.id] = plan.change.value.map { .value($0, isDefault: plan.setting.macDefault?.matches($0) ?? false) } ?? .action(done: true)
            if !isDryRun { await reread(plan.setting) }
        }
        return (worked, failed)
    }

    private static func adminCommands(in entry: HistoryEntry) -> [AdminCommand] {
        entry.restores.compactMap { if case .admin(let command) = $0 { command } else { nil } }
    }

    func setting(for entry: HistoryEntry) -> Setting? {
        catalog.first { $0.id == entry.settingID }
    }

    /// Quits a regular app politely, then opens it again, so it reads its new settings.
    func reopen(_ app: RelaunchedApp) async {
        appsToReopen.removeAll { $0 == app }
        guard let bundleID = app.bundleIdentifier else { return }
        if isDryRun {
            Log.apply.info("Dry run: would reopen \(app.rawValue, privacy: .public)")
            return
        }
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
              let url = running.bundleURL
        else { return }
        running.terminate()
        for _ in 0..<100 where !running.isTerminated {
            try? await Task.sleep(for: .milliseconds(100))
        }
        // Still open means it asked about unsaved work; leave it to the person.
        guard running.isTerminated else { return }
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func dismissReopen(_ app: RelaunchedApp) {
        appsToReopen.removeAll { $0 == app }
    }

    private func registerUndo(of entry: HistoryEntry, setting: Setting, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            Task { @MainActor in await model.undo(entry, undoManager: undoManager) }
        }
        undoManager?.setActionName(setting.title)
    }

    private func reread(_ setting: Setting) async {
        readings[setting.id] = await services.reader.reading(of: setting)
    }

    /// Changes come in bursts; this restarts the Dock or Finder once for all of them.
    private func scheduleRelaunch(_ apps: Set<RelaunchedApp>) {
        guard !apps.isEmpty else { return }
        pendingRelaunch.formUnion(apps)
        relaunchTask?.cancel()
        relaunchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled else { return }
            let apps = pendingRelaunch
            pendingRelaunch = []
            await services.relauncher.relaunch(apps)
            for app in apps.sorted(by: { $0.rawValue < $1.rawValue }) where app.isRegularApp && !appsToReopen.contains(app) {
                if let id = app.bundleIdentifier, !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
                    appsToReopen.append(app)
                }
            }
        }
    }

    private static func summary(of value: Value?, for setting: Setting) -> String {
        if let value { return ValueLabel.text(value, for: setting) }
        if case .action(let button) = setting.control { return button }
        return ""
    }

    // MARK: Several at once

    /// One change in a batch that's reviewed before it's made.
    struct ProposedChange: Hashable, Identifiable {
        let setting: Setting
        /// In the control's stored form.
        let value: Value
        var id: String { setting.id }
    }

    /// A batch of changes in the review sheet, and which of them are ticked.
    struct BatchReview: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let changes: [ProposedChange]
        var chosen: Set<String>

        var chosenChanges: [ProposedChange] { changes.filter { chosen.contains($0.id) } }
    }

    /// Every Recommended setting the Mac doesn't follow yet and Sammy can change here. Guides,
    /// which only open System Settings, and one-time actions are left to their own rows, and
    /// so is anything already waiting for a password or a restart.
    var recommendedChanges: [ProposedChange] {
        listed.compactMap { setting in
            guard setting.rating == .recommended, !setting.isGuide, let value = setting.suggested,
                  differsFromSuggestion(setting), blocker(for: setting) == nil,
                  pending(for: setting) == nil, queued(for: setting) == nil else { return nil }
            return ProposedChange(setting: setting, value: value)
        }
    }

    /// Opens the review sheet with every Recommended change, all ticked.
    func reviewRecommended() {
        let changes = recommendedChanges
        guard !changes.isEmpty else { return }
        review = BatchReview(
            title: String(localized: "Use Recommended Settings"),
            message: String(localized: "These settings aren't set the way Sammy recommends. Untick any you want to keep as they are. Each change can be undone from History."),
            changes: changes,
            chosen: Set(changes.map(\.id))
        )
    }

    /// The settings Ask Sammy may change, with what each is now. Risky ones are left to their own
    /// rows, whose notes say what they cost.
    var askable: [(setting: Setting, now: Value?)] {
        listed.filter { $0.rating != .risky && !$0.isGuide && blocker(for: $0) == nil && pending(for: $0) == nil && queued(for: $0) == nil }
            .map { ($0, readings[$0.id]?.value ?? $0.macDefault) }
    }

    /// Opens the review sheet with what Ask Sammy picked.
    func reviewAnswer(_ changes: [ProposedChange], to request: String) {
        review = BatchReview(
            title: "“\(request)”",
            message: String(localized: "Apple Intelligence picked these on this Mac. It can be wrong, so untick any you don't want. Each change can be undone from History."),
            changes: changes,
            chosen: Set(changes.map(\.id))
        )
    }

    /// Makes the ticked changes in the review sheet and closes it.
    func applyReview(undoManager: UndoManager?) async {
        guard let review else { return }
        self.review = nil
        await apply(review.chosenChanges, undoManager: undoManager)
    }

    /// Makes a batch of changes: most at once, the admin ones together after one password, and
    /// the ones that can break things into the restart queue. Admin changes whose password is
    /// refused wait in the pending bar, as a single one would. Returns how many were made or
    /// queued for a restart.
    @discardableResult
    func apply(_ changes: [ProposedChange], undoManager: UndoManager?) async -> Int {
        guard !isApplyingAdmin else { return 0 }
        var admin: [PendingChange] = []
        var failed: [String] = []
        var done = 0
        for change in changes where blocker(for: change.setting) == nil {
            let setting = change.setting
            if setting.waitsForRestart {
                Self.hold(setting, change.value, in: &restartQueue, current: readings[setting.id])
                done += 1
            } else if SettingsApplier.support(for: setting) == .admin {
                admin.append(PendingChange(settingID: setting.id, value: change.value))
            } else {
                do {
                    try await applyDirectly(setting, to: change.value, undoManager: undoManager)
                    done += 1
                } catch {
                    Log.apply.error("Couldn't change \(setting.id, privacy: .public): \(error.logCode, privacy: .public)")
                    failed.append(setting.title)
                }
            }
        }
        await services.history.save(history)
        if !admin.isEmpty {
            isApplyingAdmin = true
            let result = await runAdmin(admin, undoManager: undoManager) { count, title in
                count == 1
                    ? String(localized: "Sammy needs an administrator password to change “\(title)”.")
                    : String(localized: "Sammy needs an administrator password to change \(count) settings.")
            }
            isApplyingAdmin = false
            if let result {
                done += result.worked.count
                failed += result.failed
                pendingAdmin.removeAll { result.worked.contains($0.settingID) }
                await services.history.save(history)
            } else {
                for change in admin {
                    if let setting = setting(change.settingID) { Self.hold(setting, change.value, in: &pendingAdmin, current: readings[setting.id]) }
                }
            }
        }
        if !failed.isEmpty {
            errorMessage = String(localized: "Couldn't change: \(failed.joined(separator: ", ")).")
        }
        return done
    }

    // MARK: Profiles

    struct ProfileNotice: Equatable {
        let title: String
        let message: String
    }

    /// This Mac's setup as Sammy reads it now: every setting with a value other than macOS's
    /// own. What you set but the Mac doesn't have, because it still waits or macOS undid it, is
    /// kept as you set it. Guides and one-time actions aren't kept.
    func currentProfile() -> Profile {
        var settings: [String: Value] = [:]
        for setting in listed where !setting.isGuide {
            if case .value(let value, isDefault: false) = readings[setting.id] { settings[setting.id] = value }
        }
        let wanted = changedSince.map { ($0.id, $0.value) } + (pendingAdmin + restartQueue).compactMap { change in change.value.map { (change.settingID, $0) } }
        for (id, value) in wanted {
            guard let setting = setting(id), !setting.isGuide else { continue }
            if case .action = setting.control { continue }
            settings[id] = setting.macDefault?.matches(value) == true ? nil : value
        }
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return Profile(settings: settings, saved: .now, macOS: "\(system.majorVersion).\(system.minorVersion)")
    }

    /// Reads a profile file and shows what it would change, or says why it can't.
    func openProfile(_ url: URL) async {
        let name = url.deletingPathExtension().lastPathComponent
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let profile = try Profile.read(Data(contentsOf: url))
            if !hasRead { await refresh() }
            reviewProfile(profile, named: name)
        } catch Profile.Failure.newerVersion {
            profileNotice = ProfileNotice(title: String(localized: "Couldn't Open the Setup"), message: String(localized: "“\(name)” was saved by a newer version of Sammy. Update Sammy to apply it."))
        } catch {
            profileNotice = ProfileNotice(title: String(localized: "Couldn't Open the Setup"), message: String(localized: "Sammy couldn't read “\(url.lastPathComponent)” as a saved setup."))
        }
    }

    /// Opens the review sheet with each setting the profile sets that this Mac doesn't have
    /// yet. Settings this Sammy doesn't know, or can't change here, are counted and left out.
    func reviewProfile(_ profile: Profile, named name: String) {
        var changes: [ProposedChange] = []
        var matching = 0
        var needAccess = 0
        var leftOut = profile.settings.keys.filter { id in !listed.contains { $0.id == id } }.count
        for setting in listed {
            guard let raw = profile.settings[setting.id] else { continue }
            let value = raw.shaped(like: setting)
            if readings[setting.id]?.value?.matches(value) == true {
                matching += 1
                continue
            }
            if case .action = setting.control {
                leftOut += 1
                continue
            }
            guard !setting.isGuide, blocker(for: setting) == nil else {
                if setting.needs.contains(.fullDiskAccess), !services.reader.hasFullDiskAccess { needAccess += 1 } else { leftOut += 1 }
                continue
            }
            changes.append(ProposedChange(setting: setting, value: value))
        }
        let access = needAccess == 0 ? "" : " " + (needAccess == 1
            ? String(localized: "1 needs Full Disk Access. Allow it, then open the file again.")
            : String(localized: "\(needAccess) need Full Disk Access. Allow it, then open the file again."))
        let left = access + (leftOut == 0 ? "" : " " + (leftOut == 1
            ? String(localized: "1 can't be changed here or isn't in this version of Sammy, and is left out.")
            : String(localized: "\(leftOut) can't be changed here or aren't in this version of Sammy, and are left out.")))
        guard !changes.isEmpty else {
            profileNotice = ProfileNotice(title: String(localized: "Nothing to Change"), message: String(localized: "This Mac already matches “\(name)”.") + left)
            return
        }
        var message = changes.count == 1
            ? String(localized: "“\(name)” changes 1 setting on this Mac.")
            : String(localized: "“\(name)” changes \(changes.count) settings on this Mac.")
        if matching > 0 { message += " " + (matching == 1 ? String(localized: "1 already matches.") : String(localized: "\(matching) already match.")) }
        message += left + " " + String(localized: "Untick any you want to keep as they are. Each change can be undone from History.")
        review = BatchReview(title: String(localized: "Apply “\(name)”"), message: message, changes: changes, chosen: Set(changes.map(\.id)))
    }

    // MARK: For the menu bar

    /// Changes that wait for a password or a restart, so the Mac doesn't have them yet.
    var unappliedCount: Int { pendingAdmin.count + restartQueue.count }

    /// Everything about settings that waits for the user.
    var waitingCount: Int { unappliedCount + changedSince.count }

    /// The newest change that can still be undone.
    var latestUndoable: HistoryEntry? { history.last(where: canUndo) }

    /// Settings not set the way Sammy suggests, whatever the list's search and filters.
    var notSuggestedCount: Int { listed.filter(differsFromSuggestion).count }

    var hasRead: Bool { !readings.isEmpty }

    /// Lists every setting not set as suggested, clearing the search and other filters so the
    /// list matches the count the menu bar showed.
    func showNotSuggested() {
        selection = .all
        searchText = ""
        selectedTags = []
        selectedRatings = []
        show = .notSuggested
    }

    // MARK: What's shown

    var isFiltered: Bool {
        !selectedTags.isEmpty || !selectedRatings.isEmpty || show != .everything
    }

    func showEverything() {
        selectedTags = []
        selectedRatings = []
        show = .everything
    }

    /// The categories the list shows, each with its settings, after the sidebar, search, and filters.
    var shownCategories: [(category: Category, settings: [Setting])] {
        let categories: [Category] = switch selection {
        case .all: Category.allCases
        case .group(let group): group.categories
        case .category(let category): [category]
        case .smartCare, .setUp, .apps, .orphans, .developer, .plugins, .packages, .network, .wifiNetworks, .media, .listening, .lockDown, .traces, .startup, .permissions, .compress, .scrub, .blur, .transcribe, .translate, .searchable, .cutOut, .suspicious, .malwareScan, .processes, .verify, .diskMap, .icloud, .backups, .photos, .updates, .systemJunk, .largeFiles, .duplicates, .maintenance: []
        }
        let matching = listed.filter(passes)
        return categories.compactMap { category in
            let settings = matching.filter { $0.category == category }
            return settings.isEmpty ? nil : (category, settings)
        }
    }

    var shownCount: Int {
        shownCategories.reduce(0) { $0 + $1.settings.count }
    }

    /// How many of a category's settings pass the search and filters, for the sidebar.
    func count(in category: Category) -> Int {
        listed.filter { $0.category == category && passes($0) }.count
    }

    func count(in group: CategoryGroup) -> Int {
        listed.filter { $0.category.group == group && passes($0) }.count
    }

    var totalCount: Int {
        listed.filter(passes).count
    }

    /// How many settings carry a tag, or a rating, for the Filter menu.
    func count(of tag: Tag) -> Int { listed.filter { $0.tags.contains(tag) }.count }
    func count(of rating: Rating) -> Int { listed.filter { $0.rating == rating }.count }

    /// All the settings the list can show.
    var listedCount: Int { listed.count }

    func passes(_ setting: Setting) -> Bool {
        guard selectedTags.isEmpty || !setting.tags.isDisjoint(with: selectedTags),
              selectedRatings.isEmpty || selectedRatings.contains(setting.rating)
        else { return false }
        switch show {
        case .everything: break
        case .changed: guard isChanged(setting) else { return false }
        case .notSuggested: guard differsFromSuggestion(setting) else { return false }
        }
        return matchesSearch(setting)
    }

    // MARK: A setting's state

    func reading(of setting: Setting) -> Reading? {
        readings[setting.id]
    }

    /// Changed from macOS's own value. Actions count once they're done.
    func isChanged(_ setting: Setting) -> Bool {
        switch readings[setting.id] {
        case .value(_, let isDefault): !isDefault
        case .action(let done): done
        default: false
        }
    }

    /// Not set the way Sammy suggests. Unknown readings don't count either way.
    func differsFromSuggestion(_ setting: Setting) -> Bool {
        switch readings[setting.id] {
        case .value(let value, _):
            guard let suggested = setting.suggested else { return false }
            return !value.matches(suggested)
        case .notSet:
            return setting.suggested != nil
        case .action(let done):
            return !done && !setting.isGuide
        case .unknown, nil:
            return false
        }
    }

    // MARK: Search

    /// Every word typed has to appear in the title, note, category, a tag, or the key itself,
    /// so "autohide-delay" finds the setting too.
    private func matchesSearch(_ setting: Setting) -> Bool {
        let words = searchText.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let text = Self.searchText(for: setting)
        return words.allSatisfy { text.contains($0) }
    }

    private static func searchText(for setting: Setting) -> String {
        var parts = [setting.title, setting.note, setting.category.title, setting.rating.title] + setting.tags.map(\.title)
        if case .preference(let key) = setting.storage {
            parts += [key.domain, key.key]
        }
        return parts.joined(separator: " ").lowercased()
    }
}
