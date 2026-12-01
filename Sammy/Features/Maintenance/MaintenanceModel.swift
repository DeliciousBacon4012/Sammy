import Foundation
import Observation

/// Maintenance: runs the ticked tasks, the ones needing the administrator password together so
/// it's asked once, and remembers when each last worked.
@Observable
final class MaintenanceModel {
    struct Outcome: Equatable {
        let worked: Bool
        let text: String
    }

    var chosen: Set<MaintenanceTask> = []
    private(set) var running: Set<MaintenanceTask> = []
    private(set) var outcomes: [MaintenanceTask: Outcome] = [:]
    private(set) var lastRun: [MaintenanceTask: Date] = [:]

    @ObservationIgnored private let admin: any AdminRunning
    @ObservationIgnored private let commands: any CommandRunning
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isDryRun: Bool
    static let lastRunKey = "maintenance.lastRun"

    init(admin: any AdminRunning, commands: any CommandRunning, defaults: UserDefaults = .standard, isDryRun: Bool) {
        self.admin = admin
        self.commands = commands
        self.defaults = defaults
        self.isDryRun = isDryRun
        let saved = defaults.dictionary(forKey: Self.lastRunKey) as? [String: Date] ?? [:]
        lastRun = Dictionary(uniqueKeysWithValues: saved.compactMap { key, date in MaintenanceTask(rawValue: key).map { ($0, date) } })
    }

    var isRunning: Bool { !running.isEmpty }

    /// Runs the ticked tasks.
    func runChosen() async {
        await run(chosen)
    }

    func run(_ tasks: Set<MaintenanceTask>) async {
        guard !isRunning, !tasks.isEmpty else { return }
        let ordered = MaintenanceTask.allCases.filter(tasks.contains)
        running = tasks
        for task in ordered { outcomes[task] = nil }

        let needingAdmin = ordered.filter(\.needsAdmin)
        if !needingAdmin.isEmpty {
            do {
                let results = try await admin.run(needingAdmin.map { [.maintenance($0)] }, prompt: String(localized: "Sammy wants to run maintenance tasks."))
                for (task, worked) in zip(needingAdmin, results) {
                    finish(task, Outcome(worked: worked, text: worked ? String(localized: "Done.") : String(localized: "Didn't work.")))
                }
            } catch {
                let text = (error as? AdminError) == .canceled
                    ? String(localized: "The administrator password wasn't entered.")
                    : error.localizedDescription
                for task in needingAdmin { finish(task, Outcome(worked: false, text: text)) }
            }
        }

        for task in ordered where !task.needsAdmin {
            guard let command = task.command, !isDryRun else {
                finish(task, Outcome(worked: false, text: String(localized: "Not run: this is a test copy.")))
                continue
            }
            let output = await commands.run(command.tool, command.arguments)
            let summary = MaintenanceTask.summary(of: task, output: output)
            finish(task, Outcome(worked: summary.worked, text: summary.text))
        }
    }

    private func finish(_ task: MaintenanceTask, _ outcome: Outcome) {
        outcomes[task] = outcome
        running.remove(task)
        guard outcome.worked else { return }
        lastRun[task] = .now
        defaults.set(Dictionary(uniqueKeysWithValues: lastRun.map { ($0.key.rawValue, $0.value) }), forKey: Self.lastRunKey)
    }
}
