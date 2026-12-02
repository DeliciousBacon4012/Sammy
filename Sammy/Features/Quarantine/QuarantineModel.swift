import Foundation
import Observation
import OSLog

/// Sammy's quarantine: a found program is quit, whatever starts it is stopped, and the whole
/// app or file goes into Sammy's own folder with those launch jobs, where it can be put back or
/// deleted. Things the user can't move take one administrator password. Dry runs only write
/// down what they would do.
@Observable
final class QuarantineModel {
    private(set) var items: [QuarantinedItem] = []
    private(set) var isWorking = false
    var errorMessage: String?
    /// Whether the list is open, from either security page's toolbar.
    var isShowingList = false

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let admin: any AdminRunning
    @ObservationIgnored private let commands: any CommandRunning
    @ObservationIgnored private let isDryRun: Bool
    @ObservationIgnored private let home: URL
    @ObservationIgnored private let launchFolders: [URL]
    @ObservationIgnored private let running: @Sendable () -> [(pid: pid_t, path: String)]
    @ObservationIgnored private let canMove: @Sendable (URL) -> Bool
    @ObservationIgnored private let uid = Int(getuid())

    /// `canMove` says whether the user can move a file without the password; by default,
    /// whether its folder is writable.
    init(folder: URL = Quarantine.folder, admin: any AdminRunning, commands: any CommandRunning, isDryRun: Bool,
         home: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true), launchFolders: [URL]? = nil,
         running: @escaping @Sendable () -> [(pid: pid_t, path: String)] = MalwarePlaces.runningProcesses,
         canMove: @escaping @Sendable (URL) -> Bool = { FileManager.default.isWritableFile(atPath: $0.deletingLastPathComponent().path) }) {
        self.folder = folder
        self.admin = admin
        self.commands = commands
        self.isDryRun = isDryRun
        self.home = home
        self.launchFolders = launchFolders ?? Quarantine.launchFolders(home: home)
        self.running = running
        self.canMove = canMove
        load()
    }

    private var manifest: URL { folder.appendingPathComponent("Quarantine.json") }

    /// What quarantining this file would move: the whole app it's in, or the file. Nil for
    /// macOS's own files and folders that hold other things.
    func item(for url: URL) -> URL? {
        let item = Quarantine.wholeItem(for: url)
        return Quarantine.isRefused(item, home: home) ? nil : item
    }

    /// Quarantines the app or file `url` belongs to. Returns whether it worked.
    @discardableResult
    func quarantine(_ url: URL, reason: String) async -> Bool {
        guard !isWorking else { return false }
        guard let item = item(for: url) else {
            errorMessage = String(localized: "\(url.lastPathComponent) is part of macOS or a folder that holds other things, so Sammy leaves it.")
            return false
        }
        guard FileManager.default.fileExists(atPath: item.path) || isDryRun else {
            errorMessage = String(localized: "\(item.lastPathComponent) isn't there anymore.")
            return false
        }
        isWorking = true
        defer { isWorking = false }
        let (folders, running) = (launchFolders, running)
        let (jobs, pids) = await Self.look(item, folders: folders, running: running)
        let id = UUID()
        let box = folder.appendingPathComponent(id.uuidString, isDirectory: true)
        var record = QuarantinedItem(id: id, name: item.lastPathComponent, original: item.path, stored: box.appendingPathComponent("item").path,
                                     reason: reason, date: .now, byAdmin: !canMove(item), owner: 0, group: 0, jobs: [])
        let attributes = try? FileManager.default.attributesOfItem(atPath: item.path)
        record.owner = (attributes?[.ownerAccountID] as? Int) ?? uid
        record.group = (attributes?[.groupOwnerAccountID] as? Int) ?? 20
        record.jobs = jobs.enumerated().map { index, job in
            QuarantinedItem.Job(original: job.plist.path, stored: box.appendingPathComponent("job-\(index).plist").path,
                                label: job.label, isDaemon: job.isDaemon, byAdmin: !canMove(job.plist))
        }
        if isDryRun {
            Log.apply.info("Dry run: would quit \(pids.count) processes, stop \(jobs.count) launch jobs, and quarantine \(item.path, privacy: .public)")
            record.isDryRun = true
            items.insert(record, at: 0)
            save()
            return true
        }
        // Stop it first, so nothing starts it again while it moves.
        await Self.stop(pids)
        for job in jobs where !job.isDaemon {
            _ = await commands.run(.launchctl, ["bootout", "gui/\(uid)", job.plist.path])
        }
        do {
            try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        // Daemons run as root: only the administrator can stop them.
        var adminSteps: [AdminCommand] = jobs.compactMap { job in
            guard job.isDaemon, let label = job.label else { return nil }
            return .launchDaemon(label: label, plist: job.plist.path, on: false)
        }
        var userMoves: [(from: String, to: String)] = []
        let moves = [(item.path, record.stored)] + zip(jobs, record.jobs).map { ($0.plist.path, $1.stored) }
        for (from, to) in moves {
            if canMove(URL(fileURLWithPath: from)) {
                userMoves.append((from, to))
            } else {
                adminSteps.append(.quarantine(path: from, destination: to, user: uid))
            }
        }
        do {
            for move in userMoves {
                try FileManager.default.moveItem(atPath: move.from, toPath: move.to)
            }
            if !adminSteps.isEmpty {
                let worked = try await admin.run([adminSteps], prompt: String(localized: "Sammy wants to quarantine \(item.lastPathComponent)."))
                guard worked.allSatisfy(\.self) else { throw AdminError.failed }
            }
        } catch {
            // Whatever moved stays recorded, so it can still be put back.
            let moved = FileManager.default.fileExists(atPath: record.stored)
            errorMessage = (error as? AdminError) == .canceled
                ? String(localized: "The administrator password wasn't entered, so \(item.lastPathComponent) wasn't quarantined.")
                : String(localized: "\(item.lastPathComponent) couldn't be quarantined. \(error.localizedDescription)")
            guard moved else {
                try? FileManager.default.removeItem(at: box)
                return false
            }
        }
        items.insert(record, at: 0)
        save()
        Log.apply.info("Quarantined \(item.lastPathComponent, privacy: .public) with \(jobs.count) launch jobs")
        return true
    }

    /// Puts an item and its launch jobs back where they were. Its launch agents start again;
    /// its daemons start again too, with the administrator password.
    func restore(_ record: QuarantinedItem) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        if record.isDryRun {
            Log.apply.info("Dry run: would put \(record.name, privacy: .public) back")
            forget(record)
            return
        }
        let returning = [record.original] + record.jobs.filter { FileManager.default.fileExists(atPath: $0.stored) }.map(\.original)
        let taken = returning.filter { FileManager.default.fileExists(atPath: $0) }
        guard taken.isEmpty else {
            errorMessage = String(localized: "Something is already at \(taken[0]), so \(record.name) wasn't put back.")
            return
        }
        var adminSteps: [AdminCommand] = []
        do {
            if record.byAdmin {
                adminSteps.append(.putBack(path: record.stored, destination: record.original, owner: record.owner, group: record.group))
            } else {
                try FileManager.default.moveItem(atPath: record.stored, toPath: record.original)
            }
            // A job that couldn't be moved in is still where it was.
            for job in record.jobs where FileManager.default.fileExists(atPath: job.stored) {
                if job.byAdmin {
                    adminSteps.append(.putBack(path: job.stored, destination: job.original, owner: 0, group: 0))
                    if job.isDaemon, let label = job.label { adminSteps.append(.launchDaemon(label: label, plist: job.original, on: true)) }
                } else {
                    try FileManager.default.moveItem(atPath: job.stored, toPath: job.original)
                }
            }
            if !adminSteps.isEmpty {
                let worked = try await admin.run([adminSteps], prompt: String(localized: "Sammy wants to put \(record.name) back."))
                guard worked.allSatisfy(\.self) else { throw AdminError.failed }
            }
        } catch {
            errorMessage = (error as? AdminError) == .canceled
                ? String(localized: "The administrator password wasn't entered, so \(record.name) is still in quarantine.")
                : String(localized: "\(record.name) couldn't be put back. \(error.localizedDescription)")
            return
        }
        for job in record.jobs where !job.isDaemon && returning.contains(job.original) {
            _ = await commands.run(.launchctl, ["bootstrap", "gui/\(uid)", job.original])
        }
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: record.stored).deletingLastPathComponent())
        forget(record)
    }

    /// Deletes an item and its launch jobs for good. Everything in quarantine belongs to the
    /// user, so this needs no password.
    func delete(_ record: QuarantinedItem) {
        if !record.isDryRun {
            do {
                try FileManager.default.removeItem(at: URL(fileURLWithPath: record.stored).deletingLastPathComponent())
            } catch {
                errorMessage = String(localized: "\(record.name) couldn't be deleted. \(error.localizedDescription)")
                return
            }
        } else {
            Log.apply.info("Dry run: would delete \(record.name, privacy: .public) from quarantine")
        }
        forget(record)
    }

    private func forget(_ record: QuarantinedItem) {
        items.removeAll { $0.id == record.id }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: manifest), let saved = try? JSONDecoder().decode([QuarantinedItem].self, from: data) else { return }
        items = saved
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(to: manifest, options: .atomic)
        } catch {
            Log.apply.error("Couldn't save the quarantine list: \(error.logCode, privacy: .public)")
        }
    }

    @concurrent
    private static func look(_ item: URL, folders: [URL], running: @Sendable () -> [(pid: pid_t, path: String)]) async -> ([LaunchJob], [pid_t]) {
        (Quarantine.jobs(starting: item, in: folders), Quarantine.processes(inside: item, running: running()))
    }

    @concurrent
    private static func stop(_ pids: [pid_t]) async {
        Quarantine.stop(pids)
    }
}
