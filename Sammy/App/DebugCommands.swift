#if DEBUG
import AppKit

/// Lets a test script drive a debug copy without clicks: post the distributed notification
/// below with "set <id> <on|off|number|text>", "action <id>", "undo", "undoAll",
/// "applyPending", "discardPending", "restartAndApply", "dump <path>", "show <apps|all|group|category>",
/// "openApp <path>", "layout <grid|list>", "strictness <level>", "removeSelected", "putBackLast",
/// "settingsTab <general|cleanUp>", "settingsBesideMain" (moves the Settings window onto the main window's screen),
/// or "snapshot <main|settings> <path>" (draws a window into a PNG, with no screen recording needed). It does nothing unless the copy runs with
/// `-SammyDryRun 1`, so a script can never change the Mac.
@MainActor
enum DebugCommands {
    static func listen(to model: SettingsModel, apps: AppsModel) {
        guard model.isDryRun else { return }
        DistributedNotificationCenter.default().addObserver(
            forName: .init("io.github.deliciousbacon4012.Sammy.debug"), object: nil, queue: .main
        ) { note in
            guard let command = note.object as? String else { return }
            Task { @MainActor in await run(command, model: model, apps: apps) }
        }
    }

    private static func run(_ command: String, model: SettingsModel, apps: AppsModel) async {
        let parts = command.split(separator: " ", maxSplits: 2).map(String.init)
        switch (parts.first, parts.count) {
        case ("set", 3):
            guard let setting = Catalog.setting(parts[1]) else { return }
            await model.change(setting, to: value(parts[2], for: setting), undoManager: nil)
        case ("action", 2):
            guard let setting = Catalog.setting(parts[1]) else { return }
            await model.change(setting, to: nil, undoManager: nil)
        case ("undo", 1):
            if let last = model.history.last { await model.undo(last) }
        case ("undoAll", 1):
            await model.undoAll()
        case ("applyPending", 1):
            await model.applyPending(undoManager: nil)
        case ("discardPending", 1):
            model.discardPending()
        case ("restartAndApply", 1):
            await model.restartAndApply(undoManager: nil)
        case ("dump", 2):
            let readings = Catalog.all.map { "\($0.id) = \(model.reading(of: $0).map { String(describing: $0) } ?? "missing")" }
            let history = model.history.map { "history: \($0.settingID) -> \($0.summary)" }
            let reopen = model.appsToReopen.map { "reopen: \($0.rawValue)" }
            let pending = model.pendingAdmin.map { "pending: \($0.settingID) -> \($0.value.map { String(describing: $0) } ?? "action")" }
                + model.restartQueue.map { "queued: \($0.settingID) -> \($0.value.map { String(describing: $0) } ?? "action")" }
            let error = model.errorMessage.map { ["error: \($0)"] } ?? []
            try? (readings + history + reopen + pending + error).joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("show", 2):
            if parts[1] == "apps" {
                model.selection = .apps
            } else if let group = CategoryGroup(rawValue: parts[1]) {
                model.selection = .group(group)
            } else if let category = Category(rawValue: parts[1]) {
                model.selection = .category(category)
            } else {
                model.selection = .all
            }
        case ("openApp", 2):
            model.selection = .apps
            apps.open([URL(fileURLWithPath: parts[1])])
        case ("strictness", 2):
            apps.strictness = Strictness(rawValue: parts[1]) ?? .enhanced
        case ("removeSelected", 1):
            await apps.remove()
        case ("putBackLast", 1):
            if let last = apps.removals.last { await apps.putBack(last) }
        case ("settingsTab", 2):
            UserDefaults.standard.set(parts[1], forKey: AppPreference.settingsTab)
        case ("settingsBesideMain", 1):
            let main = NSApp.windows.first { $0.title == "Sammy" && $0.isVisible }
            let settings = NSApp.windows.first { $0 !== main && $0.isVisible && $0.frame.width > 300 }
            if let main, let settings {
                settings.setFrameTopLeftPoint(NSPoint(x: main.frame.minX + 60, y: main.frame.maxY - 60))
            }
        case ("snapshot", 3):
            let main = NSApp.windows.first { $0.title == "Sammy" && $0.isVisible }
            let window = parts[1] == "main" ? main : NSApp.windows.first { $0 !== main && $0.isVisible && $0.frame.width > 300 }
            // The frame view includes the title bar and toolbar, not just the content.
            guard let view = window?.contentView?.superview,
                  let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[2]))
        case ("layout", 2):
            apps.layout = AppsModel.Layout(rawValue: parts[1]) ?? .grid
        default:
            break
        }
    }

    /// "on" and "off" pick a switch's stored values; numbers and text pass through.
    private static func value(_ text: String, for setting: Setting) -> Value {
        if case .toggle(let on, let off) = setting.control, text == "on" || text == "off" {
            return text == "on" ? on : off
        }
        if let number = Int(text) { return .int(number) }
        if let number = Double(text) { return .double(number) }
        return .string(text)
    }
}
#endif
