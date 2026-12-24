#if DEBUG
import AppKit
import SwiftUI

/// Lets a test script drive a debug copy without clicks: post the distributed notification
/// below with "set <id> <on|off|number|text>", "action <id>", "undo", "undoAll",
/// "applyPending", "discardPending", "restartAndApply", "reviewRecommended", "reviewToggle <setting ID>", "reviewApply", "reviewCancel", "dumpReview <path>", "saveProfile <path>", "openProfile <path>", "dumpNotice <path>", "dump <path>", "show <apps|orphans|developer|plugins|packages|network|wifi|media|listening|lockDown|traces|startup|permissions|compress|scrub|blur|all|group|category>",
/// "openApp <path>", "layout <grid|list>", "strictness <level>", "removeSelected", "removeOrphans", "dumpOrphans <path>", "appsChanged", "putBackLast",
/// "removeDeveloper", "dumpDeveloper <path>", "removePlugins" (ticks every plug-in first), "dumpPlugins <path>",
/// "removePackages" (ticks every row first), "dumpPackages <path>", "randomizeAddress <device>", "restoreAddress <device>",
/// "addressStyle <sameMaker|random>", "dumpNetwork <path>",
/// "genericName [name]", "restoreName", "addFile <path>" (a video or an image), "compressAll", "stopCompress", "clearCompressed",
/// "videoOption <codec|quality|size|rate|audio|type> <value>", "imageOption <format|quality|side|location|camera> <value>",
/// "pdfOption quality <smaller|balanced|best>", "gifOption <side|rate> <value>" ("videoOption codec gif" makes GIFs), "replaceOriginals <on|off>", "wipeTraces", "traceSchedule <never|daily|weekly>", "traceIncluded <trace> <on|off>", "clearPasswords <0|30|60|300>", "ask <request>", "dumpAsk <path>", "dumpTraces <path>", "mediaPretend <on|off> [path]" (what the watcher reads next: the camera, and one program using a microphone), "mediaAlerts <on|off> <on|off>", "dumpMedia <path>", "dumpListening <path>", "lockDownNow", "lockDownStep <step> <on|off>", "lockDownApp <bundle ID>", "lockDownShortcut <choice>" (writes taken=… to $TMPDIR/SammyShortcut.txt), "dumpWiFi <path>", "selectWiFi <index>", "forgetWiFi" (the selection), "dumpStartup <path>", "startupSwitch <identifier> <on|off>", "dumpPermissions <path>", "resetPermission <service> <client>", "blurAdd <path>", "dumpBlur <path>", "scrubAdd <path>", "scrubReplace <on|off>", "dumpScrub <path>", "compressTab <video|image|pdf>", "dumpCompress <path>", "show verify", "verifyFile <path>", "verifyPaste <text>", "dumpVerify <path>", "explainSuspicious <index>", "explainMalware <index>", "dumpExplain <path>", "show diskMap", "mapFolder <path|disk>", "openMap <name>", "dumpDiskMap <path>", "systemData <on|off>", "dumpSystemData <path>", "show icloud", "readICloud", "icloudRemoveDownload <name>", "icloudDownload <name>", "icloudTrash <name>", "icloudDuplicates", "dumpICloud <path>", "show backups", "show photos", "photosAllow", "photosTab <videos|screenshots|duplicates|similar>", "photosSelect <file name>", "photosSelectAll", "photosDeselect", "photosConfirmDelete" (shows the confirmation), "photosDelete" (the selection, without asking), "dumpPhotos <path>", "show updates", "updatesEnabled <on|off>", "updatesCheck", "updatesInstall <app name>", "updatesUpgrade <cask>", "dumpUpdates <path>", "show transcribe", "transcribeAdd <path>", "transcribeFormat <srt|txt>", "transcribeLanguage <bcp47>", "transcribeInstall", "dumpTranscribe <path>", "show translate", "translateAdd <path>", "translateTo <language>", "dumpTranslate <path>", "show searchable", "searchableAdd <path>", "dumpSearchable <path>", "show cutOut", "cutOutAdd <path>", "dumpCutOut <path>", "trashBackup <device name>", "dumpBackups <path>", "show junk", "dumpJunk <path>", "removeJunk", "show large", "largeScope <home|disk>", "stopLarge", "dumpLarge <path>", "show duplicates", "duplicatesHome <path>", "duplicatesScope <home|disk>", "dumpDuplicates <path>", "show maintenance", "maintenanceRun <task,task>", "dumpMaintenance <path>", "eraseLatest", "clearSearch", "show smartCare", "smartCareScan", "dumpSmartCare <path>", "malwareMode <quick|full|custom>", "scanMalwareMode", "quarantineMalware <index>", "quarantineSuspicious <index>", "showQuarantine", "hideQuarantine", "restoreQuarantined <index>", "deleteQuarantined <index>", "dumpQuarantine <path>", "processFilter <all|mine|flagged>", "quitProcess <pid>", "dumpProcesses <path>", "watch <on|off>", "reviewWatched", "dumpWatch <path>" (waits 3 s for the folder watch to settle), "dumpIntelligence <app> <path>", "networkWatch <on|off>", "networkSample", "dumpTraffic <path>", "dumpTalks <app> <path>",
/// "settingsTab <general|cleanUp>", "settingsBesideMain" (moves the Settings window onto the main window's screen), "windowWidth <points>", "reveal <setting ID>" (Show in List),
/// "snapshot <main|settings|menuBar> <path>" (draws a window, or the menu bar panel off screen, into a PNG, with no
/// screen recording needed), "statusItem <path>" (draws Sammy's menu bar icon and notes how it's drawn and who takes drops on it),
/// "menuBarIcon <on|off>" (as the Settings switch does), or "closeMain".
/// It does nothing unless the copy runs with
/// `-SammyDryRun 1`, so a script can never change the Mac.
@MainActor
enum DebugCommands {
    static func listen(to model: SettingsModel, apps: AppsModel, orphans: OrphansModel, developer: DeveloperFilesModel, plugins: PluginsModel, packages: PackagesModel, network: NetworkIdentityModel, wifi: WiFiNetworksModel, media: MediaAlertsModel, listening: ListeningAppsModel, lockDown: LockDownModel, traces: TracesModel, startup: StartupItemsModel, permissions: PermissionsModel, compress: CompressModel, scrub: ScrubModel, blur: ScrubModel, suspicious: SuspiciousModel, malware: MalwareScanModel, virusTotal: VirusTotalModel, verify: VerifyModel, explain: ExplainModel, ask: AskSammy, diskMap: DiskMapModel, icloud: ICloudDriveModel, backups: DeviceBackupsModel, photos: PhotosCleanupModel, updates: UpdatesModel, transcribe: TranscribeModel, translate: TranslateModel, searchable: SearchableModel, cutOut: CutOutModel, tools: CleanUpTools) {
        guard model.isDryRun else { return }
        DistributedNotificationCenter.default().addObserver(
            forName: .init("io.github.deliciousbacon4012.Sammy.debug"), object: nil, queue: .main
        ) { note in
            guard let command = note.object as? String else { return }
            Task { @MainActor in await run(command, model: model, apps: apps, orphans: orphans, developer: developer, plugins: plugins, packages: packages, network: network, wifi: wifi, media: media, listening: listening, lockDown: lockDown, traces: traces, startup: startup, permissions: permissions, compress: compress, scrub: scrub, blur: blur, suspicious: suspicious, malware: malware, virusTotal: virusTotal, verify: verify, explain: explain, ask: ask, diskMap: diskMap, icloud: icloud, backups: backups, photos: photos, updates: updates, transcribe: transcribe, translate: translate, searchable: searchable, cutOut: cutOut, tools: tools) }
        }
    }

    private static func run(_ command: String, model: SettingsModel, apps: AppsModel, orphans: OrphansModel, developer: DeveloperFilesModel, plugins: PluginsModel, packages: PackagesModel, network: NetworkIdentityModel, wifi: WiFiNetworksModel, media: MediaAlertsModel, listening: ListeningAppsModel, lockDown: LockDownModel, traces: TracesModel, startup: StartupItemsModel, permissions: PermissionsModel, compress: CompressModel, scrub: ScrubModel, blur: ScrubModel, suspicious: SuspiciousModel, malware: MalwareScanModel, virusTotal: VirusTotalModel, verify: VerifyModel, explain: ExplainModel, ask: AskSammy, diskMap: DiskMapModel, icloud: ICloudDriveModel, backups: DeviceBackupsModel, photos: PhotosCleanupModel, updates: UpdatesModel, transcribe: TranscribeModel, translate: TranslateModel, searchable: SearchableModel, cutOut: CutOutModel, tools: CleanUpTools) async {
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
        case ("reviewRecommended", 1):
            model.reviewRecommended()
        case ("reviewToggle", 2):
            if model.review?.chosen.contains(parts[1]) == true { model.review?.chosen.remove(parts[1]) } else { model.review?.chosen.insert(parts[1]) }
        case ("reviewApply", 1):
            await model.applyReview(undoManager: nil)
        case ("reviewCancel", 1):
            model.review = nil
        case ("saveProfile", _) where parts.count >= 2:
            // The rest of the line is the path, which may have spaces.
            try? model.currentProfile().data().write(to: URL(fileURLWithPath: parts.dropFirst().joined(separator: " ")))
        case ("openProfile", _) where parts.count >= 2:
            await model.openProfile(URL(fileURLWithPath: parts.dropFirst().joined(separator: " ")))
        case ("dumpNotice", 2):
            try? "\(model.profileNotice?.title ?? "none") | \(model.profileNotice?.message ?? "")".write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("dumpReview", 2):
            let lines = ["review: \(model.review?.title ?? "none") recommended: \(model.recommendedChanges.count)"]
                + (model.review?.changes ?? []).map { "\(model.review?.chosen.contains($0.id) == true ? "[x]" : "[ ]") \($0.id) -> \(String(describing: $0.value))\($0.setting.waitsForRestart ? " restart" : $0.setting.needsAdmin ? " admin" : "")" }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("dump", 2):
            let readings = Catalog.all.map { "\($0.id) = \(model.reading(of: $0).map { String(describing: $0) } ?? "missing")" }
            let history = model.history.map { "history: \($0.settingID) -> \($0.summary)" }
            let reopen = model.appsToReopen.map { "reopen: \($0.rawValue)" }
            let pending = model.pendingAdmin.map { "pending: \($0.settingID) -> \($0.value.map { String(describing: $0) } ?? "action")" }
                + model.restartQueue.map { "queued: \($0.settingID) -> \($0.value.map { String(describing: $0) } ?? "action")" }
            let error = model.errorMessage.map { ["error: \($0)"] } ?? []
            let access = ["needingFullDiskAccess: \(model.needingFullDiskAccess.count) noteHidden: \(model.hidesFullDiskAccessNote)"]
            let status = ["status: " + StatusItem.allCases.map { "\($0.rawValue)=\(model.status(of: $0).map { String($0) } ?? "unknown")" }.joined(separator: " ")]
            try? (readings + history + reopen + pending + error + access + status).joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("show", 2):
            if parts[1] == "apps" {
                model.selection = .apps
            } else if parts[1] == "orphans" {
                model.selection = .orphans
            } else if parts[1] == "developer" {
                model.selection = .developer
            } else if parts[1] == "junk" {
                model.selection = .systemJunk
            } else if parts[1] == "large" {
                model.selection = .largeFiles
            } else if parts[1] == "duplicates" {
                model.selection = .duplicates
            } else if parts[1] == "maintenance" {
                model.selection = .maintenance
            } else if parts[1] == "setUp" {
                model.selection = .setUp
            } else if parts[1] == "smartCare" {
                model.selection = .smartCare
            } else if parts[1] == "plugins" {
                model.selection = .plugins
            } else if parts[1] == "packages" {
                model.selection = .packages
            } else if parts[1] == "traces" {
                model.selection = .traces
            } else if parts[1] == "lockDown" {
                model.selection = .lockDown
            } else if parts[1] == "listening" {
                model.selection = .listening
            } else if parts[1] == "media" {
                model.selection = .media
            } else if parts[1] == "wifi" {
                model.selection = .wifiNetworks
            } else if parts[1] == "startup" {
                model.selection = .startup
            } else if parts[1] == "permissions" {
                model.selection = .permissions
            } else if parts[1] == "suspicious" {
                model.selection = .suspicious
            } else if parts[1] == "malware" {
                model.selection = .malwareScan
            } else if parts[1] == "processes" {
                model.selection = .processes
            } else if parts[1] == "verify" {
                model.selection = .verify
            } else if parts[1] == "diskMap" {
                model.selection = .diskMap
            } else if parts[1] == "icloud" {
                model.selection = .icloud
            } else if parts[1] == "backups" {
                model.selection = .backups
            } else if parts[1] == "photos" {
                model.selection = .photos
            } else if parts[1] == "updates" {
                model.selection = .updates
            } else if parts[1] == "transcribe" {
                model.selection = .transcribe
            } else if parts[1] == "translate" {
                model.selection = .translate
            } else if parts[1] == "searchable" {
                model.selection = .searchable
            } else if parts[1] == "cutOut" {
                model.selection = .cutOut
            } else if parts[1] == "blur" {
                model.selection = .blur
            } else if parts[1] == "scrub" {
                model.selection = .scrub
            } else if parts[1] == "network" {
                model.selection = .network
            } else if parts[1] == "compress" {
                model.selection = .compress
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
        case ("appsChanged", 1):
            await orphans.appsChanged()
        case ("removeOrphans", 1):
            await orphans.remove()
        case ("dumpOrphans", 2):
            await orphans.waitForFinding()
            let lines = orphans.groups.flatMap { group in
                ["group: \(group.id) \(group.doubt.map { String(describing: $0) } ?? "sure")"]
                    + group.items.map { "  \(orphans.chosen.contains($0.url) ? "[x]" : "[ ]") \($0.kind.title): \($0.url.path)" }
            }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("removeDeveloper", 1):
            await developer.remove()
        case ("dumpJunk", 2):
            await tools.junk.waitForFinding()
            let lines = tools.junk.items.map { item in
                "\(tools.junk.chosen.contains(item.url) ? "[x]" : "[ ]") \(item.kind.title) · \(item.title) · \(tools.junk.sizes[item.url].map(String.init) ?? "?")\(item.needsAdmin ? " · admin" : "")\(item.reason.map { " · " + $0 } ?? ""): \(item.url.path)"
            }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("removeJunk", 1):
            await tools.junk.remove()
        case ("largeScope", 2):
            tools.large.scope = parts[1] == "disk" ? .wholeDisk : .home
            tools.large.find()
        case ("duplicatesHome", 2):
            tools.duplicates.home = URL(fileURLWithPath: parts[1], isDirectory: true)
            tools.duplicates.scope = .home
            tools.duplicates.find()
        case ("duplicatesScope", 2):
            tools.duplicates.scope = parts[1] == "disk" ? .wholeDisk : .home
            tools.duplicates.find()
        case ("dumpDuplicates", 2):
            // Waits for the search, then writes the timing, the counts, and each group.
            let start = ContinuousClock.now
            await tools.duplicates.waitForFinding()
            let dupes = tools.duplicates
            let head = ["scope: \(dupes.scope) stopped: \(dupes.wasStopped) waited: \(ContinuousClock.now - start)",
                        "tally: \(dupes.tally.folders) folders, \(dupes.tally.files) files; compared \(dupes.compared.done) of \(dupes.compared.of)"]
            let lines = dupes.groups.flatMap { group in
                ["group: \(group.length) bytes × \(group.files.count), frees \(dupes.freed(by: group))"]
                    + group.files.map { "  \(dupes.chosen.contains($0.url) ? "[x]" : "[ ]") freed \($0.freed): \($0.shown.path)" }
            }
            try? (head + lines).joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("maintenanceRun", 2):
            // Comma-separated task names. A dry run only logs the administrator steps.
            await tools.maintenance.run(Set(parts[1].split(separator: ",").compactMap { MaintenanceTask(rawValue: String($0)) }))
        case ("dumpMaintenance", 2):
            let maintenance = tools.maintenance
            let lines = MaintenanceTask.allCases.map { task in
                "\(task.rawValue) admin=\(task.needsAdmin) outcome=\(maintenance.outcomes[task].map { "\($0.worked) \($0.text)" } ?? "-") last=\(maintenance.lastRun[task].map { "\($0)" } ?? "-")"
            }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("eraseLatest", 1):
            // Erases the newest removal from the Trash; a dry run only logs it.
            if let latest = apps.removals.last { await apps.erase(latest) }
        case ("smartCareScan", 1):
            await tools.smartCare.scan()
        case ("dumpSmartCare", 2):
            let care = tools.smartCare
            let lines = SmartCareModel.Card.allCases.map { card in
                "\(card.rawValue): \(care.result(card).map { "\($0.headline) | \($0.detail) | size=\($0.size) look=\($0.needsLook)" } ?? "-") run=\(care.canRun(card))"
            }
            try? (["scanned=\(care.hasScanned) scanning=\(care.isScanning)"] + lines).joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("stopLarge", 1):
            tools.large.stop()
        case ("dumpLarge", 2):
            // Waits for the walk, then writes the timing, the tally, and the files.
            let start = ContinuousClock.now
            await tools.large.waitForFinding()
            let large = tools.large
            let cutoff = large.oldCutoff
            let head = ["scope: \(large.scope) stopped: \(large.wasStopped) waited: \(ContinuousClock.now - start)",
                        "tally: \(large.tally.folders) folders, \(large.tally.files) files, \(large.tally.bytes) bytes, \(large.tally.unreadable) unreadable"]
            let lines = large.files.map { file in
                "\(large.chosen.contains(file.url) ? "[x]" : "[ ]") \(file.kind.title) · \(file.size)\(file.isOld(before: cutoff) ? " · old" : ""): \(file.shown.path)"
            }
            try? (head + lines).joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("dumpDeveloper", 2):
            await developer.waitForFinding()
            let lines = developer.items.map { item in
                "\(developer.chosen.contains(item.url) ? "[x]" : "[ ]") \(item.kind.title) · \(item.title) · \(developer.sizes[item.url].map(String.init) ?? "?"): \(item.url.path)"
            }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("removePlugins", 1):
            plugins.chosen = Set(plugins.movable.map(\.url))
            await plugins.remove()
        case ("dumpPlugins", 2):
            await plugins.waitForFinding()
            let lines = plugins.items.map { item in
                "\(plugins.chosen.contains(item.url) ? "[x]" : "[ ]") \(item.kind.title) · \(item.name) · \(item.detail) · admin=\(item.needsAdmin) · \(plugins.sizes[item.url].map(String.init) ?? "?"): \(item.url.path)"
            }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("removePackages", 1):
            packages.chosen = Set(packages.files.map(\.url))
            await packages.remove()
        case ("dumpPackages", 2):
            await packages.waitForFinding()
            let lines = packages.packages.flatMap { package in
                ["package: \(package.id) \(package.version ?? "?")"] + package.files.map { file in
                    "  \(packages.chosen.contains(file.url) ? "[x]" : "[ ]") \(file.isReceipt ? "receipt" : "file") admin=\(file.needsAdmin) \(packages.size(of: file).map(String.init) ?? "?"): \(file.url.path)"
                }
            }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("randomizeAddress", 2), ("restoreAddress", 2):
            if !network.hasRead { await network.read() }
            guard let interface = network.interfaces.first(where: { $0.device == parts[1] }) else { return }
            if parts[0] == "randomizeAddress" { await network.randomize(interface) } else { await network.restore(interface) }
        case ("genericName", _):
            if !network.hasRead { await network.read() }
            await network.names.useGeneric(parts.count > 1 ? parts.dropFirst().joined(separator: " ") : network.names.genericName())
        case ("addFile", _) where parts.count > 1, ("addVideo", _) where parts.count > 1:
            compress.add([URL(fileURLWithPath: parts.dropFirst().joined(separator: " "))])
        case ("compressAll", 1):
            compress.compressAll()
        case ("stopCompress", 1):
            compress.cancelAll()
        case ("clearCompressed", 1):
            compress.clearFinished()
        case ("videoOption", 3):
            let value = parts[2]
            switch parts[1] {
            case "codec":
                compress.gifSettings.makesGIFs = value == "gif"
                if let codec = VideoSettings.Codec(rawValue: value) { compress.videoSettings.codec = codec }
            case "quality": compress.videoSettings.quality = VideoSettings.Quality(rawValue: value) ?? .balanced
            case "size": compress.videoSettings.maxShortSide = Int(value)
            case "rate": compress.videoSettings.maxFrameRate = Int(value)
            case "audio": compress.videoSettings.removesAudio = value == "off"
            case "type": compress.videoSettings.container = VideoSettings.Container(rawValue: value) ?? .mp4
            default: break
            }
        case ("imageOption", 3):
            let value = parts[2]
            switch parts[1] {
            case "format": compress.imageSettings.format = ImageSettings.Format(rawValue: value) ?? .original
            case "quality": compress.imageSettings.quality = ImageSettings.Quality(rawValue: value) ?? .balanced
            case "side": compress.imageSettings.maxLongSide = Int(value)
            case "location": compress.imageSettings.removesLocation = value == "remove"
            case "camera": compress.imageSettings.removesCameraDetails = value == "remove"
            default: break
            }
        case ("gifOption", 3):
            if parts[1] == "side" { compress.gifSettings.maxSide = Int(parts[2]) }
            if parts[1] == "rate", let rate = Int(parts[2]) { compress.gifSettings.frameRate = rate }
        case ("pdfOption", 3) where parts[1] == "quality":
            compress.pdfSettings.quality = PDFSettings.Quality(rawValue: parts[2]) ?? .balanced
        case ("wipeTraces", 1):
            await traces.wipe()
        case ("traceSchedule", 2):
            traces.schedule = WipeSchedule(rawValue: parts[1]) ?? .never
        case ("ask", _) where parts.count >= 2:
            // The rest of the line is the request. The answer opens in the review sheet.
            let request = parts.dropFirst().joined(separator: " ")
            model.searchText = request
            ask.ask(request, in: model)
            await ask.waitUntilDone()
        case ("dumpAsk", 2):
            let lines = model.review?.changes.map { "\($0.id) = \(ValueLabel.text($0.value, for: $0.setting))" } ?? ["\(ask.state)"]
            try? (["“\(model.searchText)”"] + lines).joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("clearPasswords", 2):
            traces.clipboard.delay = PasswordClearing(rawValue: Int(parts[1]) ?? 0) ?? .never
        case ("traceIncluded", 3):
            if let trace = Trace(rawValue: parts[1]) {
                if parts[2] == "on" { traces.included.insert(trace) } else { traces.included.remove(trace) }
            }
        case ("dumpTraces", 2):
            if !traces.hasRead { await traces.read() }
            let lines = Trace.allCases.map { "\($0.rawValue) count=\(traces.counts[$0].map(String.init) ?? "none") included=\(traces.included.contains($0))" }
                + ["schedule=\(traces.schedule.rawValue) lastWiped=\(traces.lastWiped.map { "\($0)" } ?? "never") failed=\(traces.failed.map(\.rawValue).sorted())"]
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("dumpStartup", 2):
            await startup.read()
            let lines = startup.items.map { item in
                "\(item.kind.rawValue) \(item.name) | \(item.identifier) | developer=\(item.developer ?? "none") team=\(item.teamID ?? "none") off=\(item.isOff) launchdOff=\(item.isDisabledByLaunchd) switchable=\(item.canSwitch) legacy=\(item.isLegacy) everyone=\(item.isSystemWide) parent=\(item.parentName ?? "none") app=\(item.appURL?.path ?? "none") url=\(item.url?.path ?? "none") appeared=\(item.appeared.map { "\($0)" } ?? "none")"
            }
            try? (["failed=\(startup.failed)"] + lines).joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("startupSwitch", 3):
            if let item = startup.items.first(where: { $0.identifier == parts[1] }) {
                await startup.set(item, on: parts[2] == "on")
            }
        case ("dumpPermissions", 2):
            await permissions.read()
            let lines = permissions.sections.flatMap { section in
                section.grants.map { "\(section.permission.serviceName) \(permissions.name(of: $0)) | \($0.client) allowed=\($0.isAllowed) limited=\($0.isLimited) target=\(permissions.targetName(of: $0) ?? "none") reset=\($0.canReset) app=\(permissions.apps[$0.client]?.path ?? "none")" }
            }
            try? (["needsAccess=\(permissions.needsAccess)"] + lines).joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("resetPermission", 3):
            if let grant = permissions.grants.first(where: { $0.permission.serviceName == parts[1] && $0.client == parts[2] }) {
                await permissions.reset(grant)
            }
        case ("blurAdd", 2):
            blur.add([URL(fileURLWithPath: parts[1])])
        case ("dumpBlur", 2):
            await blur.waitUntilDone()
            let lines = blur.jobs.map { "\($0.source.lastPathComponent) state=\($0.state) covered=\($0.covered.map(String.init) ?? "none")" }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("scrubAdd", 2):
            scrub.add([URL(fileURLWithPath: parts[1])])
        case ("scrubReplace", 2):
            scrub.replacesOriginals = parts[1] == "on"
        case ("dumpScrub", 2):
            await scrub.waitUntilDone()
            let lines = scrub.jobs.map { "\($0.source.lastPathComponent) kind=\($0.kind) state=\($0.state)" }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("replaceOriginals", 2):
            compress.replacesOriginals = parts[1] == "on"
        case ("compressTab", 2):
            UserDefaults.standard.set(parts[1], forKey: "compress.optionsTab")
        case ("dumpCompress", 2):
            let lines = compress.jobs.map { job in
                "\(job.source.lastPathComponent) before=\(job.before) estimate=\(compress.estimate(for: job).map(String.init) ?? "?") details=\(job.details.map { "\(Int($0.size.width))x\(Int($0.size.height)) \($0.duration.map { "\($0)s" } ?? "-") \($0.frameRate.map { "\($0)fps" } ?? "-") pages=\($0.pages.map(String.init) ?? "-") thumb=\($0.thumbnail != nil)" } ?? "none") kind=\(job.kind) state=\(job.state)"
            } + ["video: \(compress.videoSettings)", "image: \(compress.imageSettings)", "pdf: \(compress.pdfSettings)", "gif: \(compress.gifSettings)"]
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("restoreName", 1):
            await network.names.restore()
        case ("addressStyle", 2):
            network.style = AddressStyle(rawValue: parts[1]) ?? .sameMaker
        case ("scanSuspicious", 1):
            await suspicious.scan()
        case ("dumpSuspicious", 2):
            if !suspicious.hasScanned { await suspicious.scan() }
            let lines = suspicious.findings.map { "\($0.source.rawValue) | \($0.name) | \($0.rules.map(\.rawValue).joined(separator: ",")) | \($0.developer ?? "-") | \($0.detail ?? "-")" }
            try? (lines + ["missedStartup: \(suspicious.missedStartupItems)"]).joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("scanMalware", 2):
            malware.scan([URL(fileURLWithPath: parts[1])])
        case ("quarantineMalware", 2):
            await malware.waitUntilDone()
            if let index = Int(parts[1]), malware.findings.indices.contains(index) {
                let finding = malware.findings[index]
                if await tools.quarantine.quarantine(finding.url, reason: "XProtect: " + finding.matches.map(\.title).joined(separator: ", ")),
                   let item = tools.quarantine.item(for: finding.url) {
                    malware.forget(inside: item)
                }
            }
        case ("quarantineSuspicious", 2):
            if !suspicious.hasScanned { await suspicious.scan() }
            if let index = Int(parts[1]), suspicious.findings.indices.contains(index),
               let url = suspicious.findings[index].program ?? suspicious.findings[index].url {
                if await tools.quarantine.quarantine(url, reason: suspicious.findings[index].rules.map(\.title).joined(separator: ", ")),
                   let item = tools.quarantine.item(for: url) {
                    suspicious.forget(inside: item)
                }
            }
        case ("showQuarantine", 1):
            tools.quarantine.isShowingList = true
        case ("hideQuarantine", 1):
            tools.quarantine.isShowingList = false
        case ("restoreQuarantined", 2):
            if let index = Int(parts[1]), tools.quarantine.items.indices.contains(index) { await tools.quarantine.restore(tools.quarantine.items[index]) }
        case ("deleteQuarantined", 2):
            if let index = Int(parts[1]), tools.quarantine.items.indices.contains(index) { tools.quarantine.delete(tools.quarantine.items[index]) }
        case ("dumpQuarantine", 2):
            let lines = tools.quarantine.items.map { "\($0.name) | \($0.original) | \($0.reason) | jobs=\($0.jobs.count) admin=\($0.byAdmin) dry=\($0.isDryRun)" }
            try? (lines + ["error: \(tools.quarantine.errorMessage ?? "-")"]).joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("processFilter", 2):
            if let filter = ProcessesModel.Filter(rawValue: parts[1]) { tools.processes.filter = filter }
        case ("quitProcess", 2):
            if let pid = pid_t(parts[1]), let process = tools.processes.processes.first(where: { $0.pid == pid }) {
                tools.processes.quit(process, force: false)
            }
        case ("dumpProcesses", 2):
            await tools.processes.sample()
            let model = tools.processes
            let top = model.processes.sorted { $0.cpuKey > $1.cpuKey }.prefix(5).map { "\($0.name) cpu=\($0.cpu ?? -1) mem=\($0.memory ?? 0)" }
            let flagged = model.processes.filter { !$0.rules.isEmpty }.map { "\($0.name) | \($0.rules.map(\.rawValue).joined(separator: ","))" }
            let net = model.processes.filter { $0.receiving != nil }.count
            let lines = ["count=\(model.processes.count) mine=\(model.processes.filter(\.isMine).count) withNetwork=\(net) shown=\(model.shown.count)"] + top + ["flagged:"] + flagged
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("watch", 2):
            tools.watch.isOn = parts[1] == "on"
        case ("reviewWatched", 1):
            malware.scan(tools.watch.takeFound())
        case ("dumpWatch", 2):
            try? await Task.sleep(for: .seconds(3))
            await tools.watch.waitUntilIdle()
            let watch = tools.watch
            let lines = ["on=\(watch.isOn) jobs=\(watch.alertsNewJobs) checked=\(watch.checkedCount)",
                         "watched=" + (watch.watched.checked + watch.watched.launch).map(\.path).joined(separator: ",")]
                + watch.found.map { "\($0.id) | \($0.matches.map(\.rule).joined(separator: ","))" }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("malwareMode", 2):
            if let mode = MalwareScanMode(rawValue: parts[1]) { malware.mode = mode }
        case ("scanMalwareMode", 1):
            malware.scan(malware.mode)
        case ("stopMalware", 1):
            malware.stop()
        case ("dumpMalware", 2):
            await malware.waitUntilDone()
            let lines = malware.findings.map { "\($0.id) | \($0.matches.map(\.rule).joined(separator: ","))" }
            let tally = malware.tally
            try? (lines + ["phase: \(malware.phase) rules: \(malware.ruleCount ?? -1) total: \(tally.total) scanned: \(tally.scanned) tooBig: \(tally.tooBig) unreadable: \(tally.unreadable) timedOut: \(tally.timedOut) notPrograms: \(tally.notPrograms) inCloud: \(tally.inCloud) archives: \(tally.archives) inside: \(tally.insideArchives) archivesSkipped: \(tally.archivesSkipped) mode: \(malware.scannedMode?.rawValue ?? "-")"])
                .joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("vtCheck", 2):
            await virusTotal.checkFile(URL(fileURLWithPath: parts[1]))
        case ("dumpVirusTotal", 2):
            let lines = virusTotal.outcomes.map { "\($0.key.absoluteString) | \($0.value)" } + virusTotal.uploaded.map { "uploaded \($0.absoluteString)" }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("verifyFile", _) where parts.count >= 2:
            verify.open(URL(fileURLWithPath: parts.dropFirst().joined(separator: " ")))
            await verify.waitUntilRead()
        case ("verifyPaste", _):
            verify.pasted = parts.dropFirst().joined(separator: " ")
        case ("dumpVerify", 2):
            await verify.waitUntilRead()
            let hashes = FileHasher.Algorithm.allCases.map { "\($0.title): \(verify.hashes?[$0] ?? "-")" }
            let signature = verify.signature.map { "kind=\($0.kind) apple=\($0.isApple) developer=\($0.developer ?? "-") team=\($0.teamID ?? "-") notarized=\($0.notarized.map(String.init) ?? "-")" } ?? "-"
            try? ([verify.file?.path ?? "-", "folder=\(verify.isFolder) unreadable=\(verify.unreadable)"] + hashes + ["comparison: \(verify.comparison)", "signature: \(signature)"])
                .joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("explainSuspicious", 2):
            if !suspicious.hasScanned { await suspicious.scan() }
            if let index = Int(parts[1]), suspicious.findings.indices.contains(index) {
                let finding = suspicious.findings[index]
                explain.explain(finding.id, prompt: FindingExplainer.prompt(for: finding))
            }
        case ("explainMalware", 2):
            await malware.waitUntilDone()
            if let index = Int(parts[1]), malware.findings.indices.contains(index) {
                let finding = malware.findings[index]
                explain.explain("malware:" + finding.id, prompt: FindingExplainer.prompt(for: finding))
            }
        case ("dumpExplain", 2):
            await explain.waitUntilDone()
            try? explain.states.map { "\($0.key) | \($0.value)" }.sorted().joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("mapFolder", _) where parts.count >= 2:
            let folder = parts.dropFirst().joined(separator: " ")
            if folder == "disk" { diskMap.mapWholeDisk() } else { diskMap.scan(URL(fileURLWithPath: folder)) }
            await diskMap.waitUntilDone()
        case ("trashBackup", _) where parts.count >= 2:
            await backups.waitUntilRead()
            let name = parts.dropFirst().joined(separator: " ")
            if let backup = backups.backups?.first(where: { $0.deviceName == name }) { backups.moveToTrash(backup) }
        case ("dumpBackups", 2):
            if backups.backups == nil { backups.read() }
            await backups.waitUntilRead()
            let older = backups.older
            let lines = ["needsAccess: \(backups.needsAccess) size: \(backups.size)"]
                + (backups.backups?.map { "\($0.deviceName) | \($0.kind) | \($0.osVersion ?? "-") | \($0.size) | encrypted=\($0.isEncrypted) older=\(older.contains($0.url))" } ?? [])
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("photosAllow", 1):
            photos.requestAccess()
            try? await Task.sleep(for: .milliseconds(200))
            await photos.waitUntilRead()
        case ("photosTab", 2):
            if let tab = PhotosCleanupModel.Tab(rawValue: parts[1]) { photos.tab = tab }
            photos.compareIfNeeded()
            await photos.waitUntilRead()
        case ("photosSelect", _) where parts.count >= 2:
            // A stand-in library's items are files; the rest of the line is one's name.
            await photos.waitUntilRead()
            let name = parts.dropFirst().joined(separator: " ")
            if let item = photos.items?.first(where: { ($0.id as NSString).lastPathComponent == name }) { photos.toggle(item) }
        case ("photosSelectAll", 1):
            await photos.waitUntilRead()
            photos.selectAll()
        case ("photosDeselect", 1):
            photos.selection = []
        case ("photosConfirmDelete", 1):
            photos.isConfirmingDelete = true
        case ("photosDelete", 1):
            photos.deleteSelected()
            await photos.waitUntilRead()
        case ("dumpPhotos", 2):
            if photos.items == nil { photos.read() }
            await photos.waitUntilRead()
            let name = { (item: PhotoItem) in (item.id as NSString).lastPathComponent }
            let lines = ["access: \(photos.access) tab: \(photos.tab.rawValue) items: \(photos.items?.count ?? -1) selected: \(photos.selection.map { ($0 as NSString).lastPathComponent }.sorted())"]
                + photos.bigVideos.map { "video | \(name($0)) | \($0.size ?? -1)" }
                + photos.screenshots.map { "screenshot | \(name($0)) | \($0.size ?? -1)" }
                + (photos.duplicates ?? []).map { "duplicates | " + $0.map(name).joined(separator: ", ") }
                + (photos.similar ?? []).map { "similar | " + $0.map(name).joined(separator: ", ") }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("updatesEnabled", 2):
            updates.isEnabled = parts[1] == "on"
        case ("updatesInstall", _) where parts.count >= 2:
            // The rest of the line is the app's name, which may have spaces.
            let name = parts.dropFirst().joined(separator: " ")
            if let app = updates.apps?.first(where: { $0.app.name == name }) { updates.update(app) }
            await updates.waitUntilDone()
        case ("transcribeAdd", _) where parts.count >= 2:
            // The rest of the line is the path, which may have spaces.
            transcribe.add([URL(fileURLWithPath: parts.dropFirst().joined(separator: " "))])
        case ("translateAdd", _) where parts.count >= 2:
            translate.add([URL(fileURLWithPath: parts.dropFirst().joined(separator: " "))])
            await translate.waitUntilDone()
        case ("searchableAdd", _) where parts.count >= 2:
            searchable.add([URL(fileURLWithPath: parts.dropFirst().joined(separator: " "))])
            await searchable.waitUntilDone()
        case ("cutOutAdd", _) where parts.count >= 2:
            cutOut.add([URL(fileURLWithPath: parts.dropFirst().joined(separator: " "))])
            await cutOut.waitUntilDone()
        case ("dumpCutOut", 2):
            await cutOut.waitUntilDone()
            try? cutOut.jobs.map { "\($0.source.lastPathComponent) state=\($0.state)" }.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("dumpSearchable", 2):
            await searchable.waitUntilDone()
            try? searchable.jobs.map { "\($0.source.lastPathComponent) state=\($0.state)" }.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("translateTo", 2):
            translate.target = parts[1]
        case ("dumpTranslate", 2):
            translate.loadLanguages()
            await translate.waitUntilDone()
            let lines = ["source: \(translate.source) target: \(translate.target) languages: \(translate.languages.joined(separator: ","))"]
                + translate.jobs.map { "\($0.source.lastPathComponent) state=\($0.state)" }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("transcribeFormat", 2):
            transcribe.format = TranscriptFormat(rawValue: parts[1]) ?? transcribe.format
        case ("transcribeLanguage", 2):
            transcribe.language = parts[1]
        case ("transcribeInstall", 1):
            transcribe.installLanguage()
            await transcribe.waitUntilDone()
        case ("dumpTranscribe", 2):
            transcribe.loadLanguages()
            await transcribe.waitUntilDone()
            let lines = ["language: \(transcribe.language) installed: \(transcribe.isLanguageInstalled) format: \(transcribe.format.rawValue) supported: \(transcribe.supported.joined(separator: ","))"]
                + transcribe.jobs.map { "\($0.source.lastPathComponent) state=\($0.state)" }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("updatesUpgrade", 2):
            if let cask = updates.casks?.first(where: { $0.token == parts[1] }) { updates.upgrade(cask) }
            await updates.waitUntilDone()
        case ("updatesCheck", 1):
            updates.check()
            await updates.waitUntilDone()
        case ("dumpUpdates", 2):
            if updates.apps == nil { updates.findApps() }
            await updates.waitUntilDone()
            let lines = ["enabled: \(updates.isEnabled) checked: \(updates.lastChecked != nil)"]
                + (updates.apps ?? []).map { app in
                    let status = switch updates.results[app.id] {
                    case nil: "-"
                    case .upToDate: "upToDate"
                    case .available(let item): "available \(item.displayVersion) (\(item.version))"
                    case .failed(let reason): "failed \(reason)"
                    }
                    return "\(app.app.name) | \(app.bundleVersion) | \(app.feed.host() ?? "") | \(status) | install=\(updates.installs[app.id].map { "\($0)" } ?? "-")"
                }
                + updates.storeApps.map { app in
                    let status = switch updates.storeResults[app.id] {
                    case nil: "-"
                    case .upToDate: "upToDate"
                    case .available(let release): "available \(release.version) id\(release.trackID)"
                    case .notListed: "notListed"
                    case .failed(let reason): "failed \(reason)"
                    }
                    return "store \(app.app.name) | \(app.app.version ?? "-") | \(status)"
                }
                + ["brew: \(updates.brewTool?.rawValue ?? "none") failed=\(updates.brewFailed)"]
                + (updates.casks ?? []).map { "cask \($0.token) | \($0.installed) → \($0.current) | install=\(updates.caskInstalls[$0.id].map { "\($0)" } ?? "-")" }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("readICloud", 1):
            icloud.read()
            await icloud.waitUntilRead()
        case (let command?, _) where ["icloudRemoveDownload", "icloudDownload", "icloudTrash"].contains(command) && parts.count >= 2:
            // The rest of the line is the file's name, which may have spaces.
            await icloud.waitUntilRead()
            let name = parts.dropFirst().joined(separator: " ")
            guard let file = icloud.drive?.files.first(where: { $0.name == name }) else { return }
            switch command {
            case "icloudRemoveDownload": icloud.removeDownload(file)
            case "icloudDownload": icloud.download(file)
            default: icloud.moveToTrash(file)
            }
        case ("icloudDuplicates", 1):
            await icloud.waitUntilRead()
            icloud.findDuplicates()
            await icloud.waitUntilRead()
        case ("dumpICloud", 2):
            await icloud.waitUntilRead()
            let drive = icloud.drive
            let lines = ["size: \(drive?.size ?? -1) onMac: \(drive?.onMac ?? -1) unreadable: \(drive?.unreadable ?? -1)"]
                + (drive?.containers.map { "\(icloud.name(of: $0)) | \($0.size) | \($0.onMac) | \($0.fileCount)" } ?? [])
                + (drive?.biggest(10).map { "file \($0.name) | \($0.size) | \(icloud.status(of: $0))" } ?? [])
                + (icloud.duplicates?.map { "duplicates \($0.map(\.name).joined(separator: ", "))" } ?? [])
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("systemData", 2):
            diskMap.showsSystemData = parts[1] == "on"
        case ("dumpSystemData", 2):
            diskMap.readSystemData()
            await diskMap.waitForSystemData()
            let data = diskMap.systemData
            let lines = ["capacity: \(data?.capacity ?? -1) available: \(data?.available ?? -1) purgeable: \(data?.purgeable ?? -1) snapshots: \(data?.snapshots.count ?? -1)"]
                + (data?.parts.map { "\($0.kind.rawValue) | \($0.size) | unreadable=\($0.unreadable)" } ?? [])
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("openMap", 2):
            if let item = diskMap.current?.children.first(where: { $0.name == parts[1] }) { diskMap.open(item) }
        case ("dumpDiskMap", 2):
            await diskMap.waitUntilDone()
            let current = diskMap.current
            let tally = diskMap.tally
            let lines = ["path: \(diskMap.path.map(diskMap.title(of:)).joined(separator: " > "))", "size: \(current?.size ?? -1) smaller: \(current?.smallerCount ?? 0) unreadable: \(current?.unreadable ?? 0)",
                         "tally: \(tally.folders) folders, \(tally.files) files, \(tally.bytes) bytes; leftOutGuarded: \(diskMap.leftOutGuarded)"]
                + (current?.children.map { "\($0.name) | \($0.size) | folder=\($0.isFolder)" } ?? [])
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("vtUpload", 2):
            _ = await virusTotal.upload(URL(fileURLWithPath: parts[1]))
        case ("addressSchedule", 2):
            network.schedule = AddressSchedule(rawValue: parts[1]) ?? .never
        case ("dumpNetwork", 2):
            if !network.hasRead { await network.read() }
            let names = network.names
            let lines = network.interfaces.map { "\($0.name) \($0.device) current=\($0.current ?? "none") hardware=\($0.hardware) origin=\(network.origin(of: $0))" }
                + ["names: \(names.names.map { "\($0.computer) | \($0.local) | \($0.host ?? "none")" } ?? "none") original=\(names.original?.computer ?? "none") canRestore=\(names.canRestore)"]
                + ["schedule: \(network.schedule.rawValue) last=\(network.lastScheduled.map { "\($0)" } ?? "none") next=\(network.nextScheduled.map { "\($0)" } ?? "none")"]
                + ["mac: \(network.mac.map { "\($0.modelName ?? "none") | \($0.modelIdentifier ?? "none") | serial=\($0.serialNumber != nil) | uuid=\($0.hardwareUUID != nil) | \($0.accountName)" } ?? "none")"]
                + ((network.errorMessage ?? names.errorMessage).map { ["error: \($0)"] } ?? [])
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("mediaPretend", _) where parts.count >= 2:
            // "mediaPretend <on|off> [path]": the camera, then one program using a microphone.
            let users = parts.dropFirst(2).enumerated().map { MicrophoneUser(pid: pid_t(90_000 + $0.offset), path: String($0.element)) }
            media.read = { MediaState(cameraOn: parts[1] == "on", microphoneUsers: users) }
        case ("mediaAlerts", 3):
            media.alertsCamera = parts[1] == "on"
            media.alertsMicrophone = parts[2] == "on"
        case ("lockDownNow", 1):
            await lockDown.lockDown()
        case ("lockDownStep", 3):
            if let step = LockDownStep(rawValue: parts[1]) {
                if parts[2] == "on" { lockDown.steps.insert(step) } else { lockDown.steps.remove(step) }
            }
        case ("lockDownShortcut", 2):
            if let choice = GlobalShortcutChoice(rawValue: parts[1]) { lockDown.shortcut = choice }
            try? "taken=\(lockDown.shortcutTaken)".write(toFile: NSTemporaryDirectory() + "SammyShortcut.txt", atomically: true, encoding: .utf8)
        case ("lockDownApp", 2):
            lockDown.add(parts[1])
        case ("networkWatch", 2):
            tools.networkWatch.isOn = parts[1] == "on"
        case ("networkSample", 1):
            await tools.networkWatch.load()
            await tools.networkWatch.sample()
        case ("dumpTraffic", 2):
            let network = tools.networkWatch
            var totals: [String: UInt64] = [:]
            for record in network.records { totals[record.program, default: 0] += record.received + record.sent }
            let lines = ["on=\(network.isOn) days=\(network.historyDays) apps=\(network.appCount) servers=\(network.serverCount) bytes=\(network.totalBytes) records=\(network.records.count)"]
                + totals.sorted { $0.value > $1.value }.prefix(30).map { "\($0.key) \($0.value)" }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("dumpTalks", 3):
            let app = URL(fileURLWithPath: parts[1])
            let report = await AppIntelligenceCache.report(for: app)
            let talks = await tools.networkWatch.talks(for: app, codeHosts: report.allHosts)
            let lines = talks.map { "\($0.isTracking ? "*" : "")\($0.name) sent=\($0.sent) received=\($0.received)" }
            try? lines.joined(separator: "\n").write(toFile: parts[2], atomically: true, encoding: .utf8)
        case ("dumpIntelligence", 3):
            let start = ContinuousClock.now
            let report = await AppIntelligenceCache.report(for: URL(fileURLWithPath: parts[1]))
            let lines = ["took=\(ContinuousClock.now - start)", "summary=\(AppIntelligence.summary(report))", "kits=\(report.kits)",
                         "capabilities=\(report.capabilities)", "entitlements=\(report.entitlements)", "asks=\(report.asks.map(\.permission))",
                         "frameworks=\(report.frameworks)", "hosts=\(report.hosts.map { $0.isTracking ? "*" + $0.name : $0.name })"]
            try? lines.joined(separator: "\n").write(toFile: parts[2], atomically: true, encoding: .utf8)
        case ("dumpListening", 2):
            await listening.read()
            let lines = ["failed=\(listening.failed)"] + listening.apps.map { "\($0.name) reachable=\($0.isReachable) signed=\($0.signer.isSigned) apple=\($0.signer.isApple) ports=\($0.sockets.map(\.port))" }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("dumpMedia", 2):
            let lines = ["camera=\(media.state.cameraOn) microphone=\(media.state.microphoneApps)"] + media.events.map { "\($0.device) on=\($0.isOn) \($0.apps)" }
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("dumpWiFi", 2):
            if !wifi.hasRead { await wifi.read() }
            let lines = ["device=\(wifi.device ?? "none") count=\(wifi.networks.count) error=\(wifi.errorMessage ?? "none")"]
            try? lines.joined(separator: "\n").write(toFile: parts[1], atomically: true, encoding: .utf8)
        case ("selectWiFi", 2):
            if let index = Int(parts[1]), wifi.networks.indices.contains(index) { wifi.selection.insert(wifi.networks[index]) }
        case ("forgetWiFi", 1):
            await wifi.forget(wifi.selection)
        case ("putBackLast", 1):
            if let last = apps.removals.last { await apps.putBack(last) }
            if orphans.hasFound { orphans.find() }
            if developer.hasFound { developer.find() }
            if plugins.hasFound { plugins.find() }
            if packages.hasFound { packages.find() }
        case ("settingsTab", 2):
            UserDefaults.standard.set(parts[1], forKey: AppPreference.settingsTab)
        case ("clearSearch", 1):
            model.searchText = ""
        case ("reveal", 2):
            model.reveal(parts[1])
        case ("windowWidth", 2):
            // Narrows the main window, to check layouts that shorten to fit.
            if let main = NSApp.windows.first(where: { $0.isMainWindowOfSammy && $0.isVisible }), let width = Double(parts[1]) {
                var frame = main.frame
                frame.size.width = width
                main.setFrame(frame, display: true)
            }
        case ("settingsBesideMain", 1):
            let main = NSApp.windows.first { $0.isMainWindowOfSammy && $0.isVisible }
            let settings = NSApp.windows.first { $0 !== main && $0.isVisible && $0.frame.width > 300 }
            if let main, let settings {
                settings.setFrameTopLeftPoint(NSPoint(x: main.frame.minX + 60, y: main.frame.maxY - 60))
            }
        case ("snapshot", 3) where parts[1] == "menuBar":
            // The real panel's glass can't be drawn this way, so a window background stands in.
            let host = NSHostingView(rootView: MenuBarPanel(model: model, orphans: orphans, lockDown: lockDown, updater: Updater(isTestCopy: true)).background(.background))
            host.frame.size = host.fittingSize
            host.appearance = NSApp.effectiveAppearance
            host.layoutSubtreeIfNeeded()
            write(host, to: parts[2])
        case ("statusItem", 2):
            let windows = NSApp.windows.filter { String(describing: type(of: $0)).contains("StatusBar") }
            func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
            let buttons = windows.compactMap(\.contentView).flatMap(all).compactMap { $0 as? NSButton }
            let notes = buttons.map { button in
                let image = button.image
                let kind = image === MenuBarIcon.alert ? "alert" : image === MenuBarIcon.plain ? "plain" : "other"
                return "button: \(kind) template=\(image?.isTemplate ?? false) appearance=\(button.effectiveAppearance.name.rawValue) size=\(image?.size ?? .zero)"
            }
            // Who takes drops on the icon: MenuBarDrop when they go to Compress.
            let drops = windows.map { window in
                let hasButton = window.contentView.map(all)?.contains { $0 is NSButton } ?? false
                return "window: \(type(of: window)) visible=\(window.isVisible) button=\(hasButton) delegate=\(window.delegate.map { String(describing: type(of: $0)) } ?? "none")"
            }
            try? (notes + drops).joined(separator: "\n").write(toFile: parts[1] + ".txt", atomically: true, encoding: .utf8)
            // The badged icon as the light and dark menu bars draw it, eight times larger.
            let scale: CGFloat = 8, side = 18 * scale
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side * 2), pixelsHigh: Int(side), bitsPerSample: 8,
                                             samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else { return }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            for (index, name) in [NSAppearance.Name.vibrantLight, .vibrantDark].enumerated() {
                let rect = NSRect(x: CGFloat(index) * side, y: 0, width: side, height: side)
                (index == 0 ? NSColor(white: 0.93, alpha: 1) : NSColor(white: 0.12, alpha: 1)).setFill()
                rect.fill()
                NSAppearance(named: name)?.performAsCurrentDrawingAppearance { MenuBarIcon.alert.draw(in: rect) }
            }
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[1]))
        case ("menuBarIcon", 2):
            UserDefaults.standard.set(parts[1] == "on", forKey: AppPreference.showsMenuBarIcon)
        case ("closeMain", 1):
            NSApp.windows.first { $0.isMainWindowOfSammy && $0.isVisible }?.close()
        case ("snapshot", 3):
            let main = NSApp.windows.first { $0.isMainWindowOfSammy && $0.isVisible }
            let window = parts[1] == "main" ? main : NSApp.windows.first { $0 !== main && $0.isVisible && $0.frame.width > 300 }
            // The frame view includes the title bar and toolbar, not just the content.
            if let view = window?.contentView?.superview { write(view, to: parts[2]) }
        case ("layout", 2):
            apps.layout = AppsModel.Layout(rawValue: parts[1]) ?? .grid
        default:
            break
        }
    }

    private static func write(_ view: NSView, to path: String) {
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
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
