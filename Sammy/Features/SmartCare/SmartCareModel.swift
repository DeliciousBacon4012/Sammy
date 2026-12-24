import Foundation

/// Smart Care: one Scan that runs the Clean Up and Protection checks at once, then a card for
/// each with what it found. Nothing changes until a card's Run, which only moves the ticked
/// System Junk to the Trash (with Put Back); the rest open their page for review.
@MainActor
@Observable
final class SmartCareModel {
    enum Card: String, CaseIterable, Identifiable {
        case cleanup, protection, applications, performance, largeFiles, duplicates

        var id: String { rawValue }

        var title: String {
            switch self {
            case .cleanup: String(localized: "Cleanup")
            case .protection: String(localized: "Protection")
            case .applications: String(localized: "Applications")
            case .performance: String(localized: "Performance")
            case .largeFiles: String(localized: "Large & Old Files")
            case .duplicates: String(localized: "Duplicates")
            }
        }

        var systemImage: String {
            switch self {
            case .cleanup: "bubbles.and.sparkles"
            case .protection: "checkmark.shield"
            case .applications: "shippingbox"
            case .performance: "gauge.with.dots.needle.67percent"
            case .largeFiles: "doc.badge.clock"
            case .duplicates: "doc.on.doc"
            }
        }

        /// The page Review opens.
        var page: SettingsModel.SidebarItem {
            switch self {
            case .cleanup: .systemJunk
            case .protection: .suspicious
            case .applications: .orphans
            case .performance: .maintenance
            case .largeFiles: .largeFiles
            case .duplicates: .duplicates
            }
        }
    }

    /// What a card says once its check is done.
    struct Result: Equatable {
        var headline: String
        var detail: String
        /// Bytes it could free, for the total.
        var size: Int64 = 0
        /// Whether it found anything worth a look.
        var needsLook = false
    }

    let junk: SystemJunkModel
    let suspicious: SuspiciousModel
    let orphans: OrphansModel
    let large: LargeFilesModel
    let duplicates: DuplicatesModel
    let maintenance: MaintenanceModel
    /// Runs a Quick malware scan for Protection; nil leaves it out.
    let malware: MalwareScanModel?
    private(set) var isScanning = false
    private(set) var hasScanned = false
    private(set) var isCleaning = false
    @ObservationIgnored private let now: () -> Date

    /// A maintenance task not run for this long counts as due.
    static let maintenanceDue: TimeInterval = 30 * 86_400

    init(junk: SystemJunkModel, suspicious: SuspiciousModel, orphans: OrphansModel, large: LargeFilesModel, duplicates: DuplicatesModel, maintenance: MaintenanceModel, malware: MalwareScanModel? = nil, now: @escaping () -> Date = { .now }) {
        self.junk = junk
        self.suspicious = suspicious
        self.orphans = orphans
        self.large = large
        self.duplicates = duplicates
        self.maintenance = maintenance
        self.malware = malware
        self.now = now
    }

    /// Runs every check at once and waits for all of them. A check already running on its own
    /// page is waited for, not started again.
    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        if !junk.isFinding { junk.find() }
        if !orphans.isFinding { orphans.find() }
        if !large.isFinding { large.find() }
        if !duplicates.isFinding { duplicates.find() }
        let protection = Task { if !suspicious.isScanning { await suspicious.scan() } }
        if let malware, malware.canScan, !malware.isScanning { malware.scan(.quick) }
        await junk.waitForFinding()
        await orphans.waitForFinding()
        await large.waitForFinding()
        await duplicates.waitForFinding()
        await protection.value
        await malware?.waitUntilDone()
        isScanning = false
        hasScanned = true
    }

    /// Whether a card's check is still going.
    func isBusy(_ card: Card) -> Bool {
        switch card {
        case .cleanup: junk.isFinding
        case .protection: suspicious.isScanning || malware?.isScanning == true
        case .applications: orphans.isFinding
        case .performance: false
        case .largeFiles: large.isFinding
        case .duplicates: duplicates.isFinding
        }
    }

    /// What a card found, or nil before its check has run.
    func result(_ card: Card) -> Result? {
        switch card {
        case .cleanup:
            guard junk.hasFound else { return nil }
            let size = junk.chosenSize
            return Result(
                headline: size > 0 ? String(localized: "\(Self.format(size)) of junk") : String(localized: "No junk to clean"),
                detail: String(localized: "\(junk.chosen.count) of \(junk.items.count) caches, logs, and installers ticked."),
                size: size, needsLook: size > 0)
        case .protection:
            guard suspicious.hasScanned, malware?.isScanning != true else { return nil }
            let serious = suspicious.seriousCount
            let count = suspicious.findings.count
            let matches = malwareMatches
            var detail = count > 0 ? String(localized: "Things that start themselves or break a security rule. Check each before removing it.") : String(localized: "No startup items or settings break the security rules.")
            if let malware, malware.phase == .done, malware.scannedMode != nil {
                detail += " " + (matches > 0
                    ? (matches == 1 ? String(localized: "1 file matches XProtect's malware rules.") : String(localized: "\(matches) files match XProtect's malware rules."))
                    : String(localized: "None of \(malware.tally.scanned.formatted()) programs match XProtect's malware rules."))
            }
            let headline = matches > 0 ? (matches == 1 ? String(localized: "1 malware match") : String(localized: "\(matches) malware matches"))
                : serious > 0 ? String(localized: "\(serious) serious") : count > 0 ? String(localized: "\(count) to look at") : String(localized: "Nothing suspicious")
            return Result(headline: headline, detail: detail, needsLook: count > 0 || matches > 0)
        case .applications:
            guard orphans.hasFound else { return nil }
            let size = orphans.totalSize ?? 0
            return Result(
                headline: orphans.groups.isEmpty ? String(localized: "No leftovers") : String(localized: "\(Self.format(size)) of leftovers"),
                detail: orphans.groups.isEmpty ? String(localized: "No files from apps that are gone.") : orphans.groups.count == 1 ? String(localized: "Files from 1 app that's gone. Check it's really gone first.") : String(localized: "Files from \(orphans.groups.count) apps that are gone. Check they're really gone first."),
                size: size, needsLook: !orphans.groups.isEmpty)
        case .performance:
            let due = dueTasks
            return Result(
                headline: due.isEmpty ? String(localized: "Up to date") : due.count == 1 ? String(localized: "1 task due") : String(localized: "\(due.count) tasks due"),
                detail: due.isEmpty ? String(localized: "Every upkeep task ran this month.") : String(localized: "Upkeep not run this month: \(due.map(\.title).formatted(.list(type: .and)))."),
                needsLook: !due.isEmpty)
        case .largeFiles:
            guard large.hasFound else { return nil }
            let size = large.files.reduce(0) { $0 + $1.size }
            return Result(
                headline: large.files.isEmpty ? String(localized: "No large files") : large.files.count == 1 ? String(localized: "1 large file") : String(localized: "\(large.files.count) large files"),
                detail: large.files.isEmpty ? String(localized: "Nothing above the size in Settings.") : String(localized: "\(Self.format(size)) in all. Choose what to move yourself."),
                needsLook: !large.files.isEmpty)
        case .duplicates:
            guard duplicates.hasFound else { return nil }
            let size = duplicates.totalFreed
            return Result(
                headline: duplicates.groups.isEmpty ? String(localized: "No duplicates") : String(localized: "\(Self.format(size)) in extra copies"),
                detail: duplicates.groups.isEmpty ? String(localized: "No files with the same contents.") : duplicates.groups.count == 1 ? String(localized: "1 file has copies. One is kept.") : String(localized: "\(duplicates.groups.count) files have copies. One of each is kept."),
                size: size, needsLook: !duplicates.groups.isEmpty)
        }
    }

    /// Cards whose check found something worth a look.
    var lookCount: Int { Card.allCases.count { result($0)?.needsLook == true } }

    /// The scan in a few words, over the cards: malware before space, and "All clear" only when
    /// no card needs a look.
    var verdict: String {
        Self.verdict(malware: malwareMatches > 0 ? result(.protection)?.headline : nil,
                     size: Card.allCases.compactMap { result($0)?.size }.reduce(0, +), lookCount: lookCount)
    }

    static func verdict(malware: String?, size: Int64, lookCount: Int) -> String {
        if let malware { return malware }
        if size > 0 { return String(localized: "\(format(size)) to free") }
        return lookCount > 0 ? String(localized: "\(lookCount) to look at") : String(localized: "All clear")
    }

    /// Files the last Quick or Full malware scan matched.
    private var malwareMatches: Int {
        guard let malware, malware.scannedMode == .quick || malware.scannedMode == .full else { return 0 }
        return malware.findings.count
    }

    /// The page Review opens: Malware Scan when Protection found malware.
    func page(_ card: Card) -> SettingsModel.SidebarItem {
        card == .protection && malwareMatches > 0 ? .malwareScan : card.page
    }

    /// Maintenance tasks never run, or not for a month.
    var dueTasks: [MaintenanceTask] {
        let cutoff = now().addingTimeInterval(-Self.maintenanceDue)
        return MaintenanceTask.allCases.filter { (maintenance.lastRun[$0] ?? .distantPast) < cutoff }
    }

    /// Only Cleanup runs from here: its ticked items are caches, logs, and used installers.
    func canRun(_ card: Card) -> Bool {
        card == .cleanup && junk.chosenSize > 0 && !junk.isFinding && !isCleaning
    }

    /// Moves the ticked System Junk to the Trash.
    func clean() async {
        guard canRun(.cleanup) else { return }
        isCleaning = true
        await junk.remove()
        await junk.waitForFinding()
        isCleaning = false
    }

    static func format(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }
}
