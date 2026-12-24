import Foundation
import Observation
import OSLog

/// How often Wipe Traces runs by itself.
nonisolated enum WipeSchedule: String, CaseIterable, Identifiable, Sendable {
    case never, daily, weekly

    var id: Self { self }

    var interval: TimeInterval? {
        switch self {
        case .never: nil
        case .daily: 24 * 60 * 60
        case .weekly: 7 * 24 * 60 * 60
        }
    }

    var title: String {
        switch self {
        case .never: String(localized: "Never")
        case .daily: String(localized: "Every Day")
        case .weekly: String(localized: "Every Week")
        }
    }
}

/// Wipe Traces: what each trace holds, which ones to wipe, and when. Wiping can't be undone,
/// so Wipe Now asks first; a scheduled wipe leaves Finder's lists out, since it restarts Finder.
@Observable
final class TracesModel {
    /// Entries in each trace that can be counted.
    private(set) var counts: [Trace: Int] = [:]
    private(set) var hasRead = false
    @ObservationIgnored private var isReading = false
    private(set) var isWiping = false
    /// The traces the last wipe couldn't clear.
    private(set) var failed: Set<Trace> = []
    private(set) var lastWiped: Date? {
        didSet { defaults.set(lastWiped, forKey: Keys.lastWiped) }
    }
    /// The checked traces. Kept between launches.
    var included: Set<Trace> {
        didSet { defaults.set(included.map(\.rawValue).sorted(), forKey: Keys.included) }
    }
    var schedule: WipeSchedule {
        didSet { defaults.set(schedule.rawValue, forKey: Keys.schedule) }
    }

    /// Clears copied passwords by itself.
    let clipboard: ClipboardGuard

    @ObservationIgnored private let wiper: TraceWiper
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var scheduleTask: Task<Void, Never>?

    private enum Keys {
        static let included = "traces.included"
        static let schedule = "traces.schedule"
        static let lastWiped = "traces.lastWiped"
    }

    init(wiper: TraceWiper, defaults: UserDefaults = .standard) {
        self.wiper = wiper
        self.defaults = defaults
        clipboard = ClipboardGuard(
            board: .general { [clear = wiper.clearClipboard, isDryRun = wiper.isDryRun] in
                if isDryRun { Log.apply.info("Dry run: would clear a copied password") } else { clear() }
            },
            defaults: defaults
        )
        included = defaults.stringArray(forKey: Keys.included).map { Set($0.compactMap(Trace.init(rawValue:))) }
            ?? Set(Trace.allCases.filter(\.isIncludedAtFirst))
        schedule = defaults.string(forKey: Keys.schedule).flatMap(WipeSchedule.init(rawValue:)) ?? .never
        lastWiped = defaults.object(forKey: Keys.lastWiped) as? Date
    }

    var isDryRun: Bool { wiper.isDryRun }

    /// The checked traces Sammy clears itself.
    var wipeable: Set<Trace> { included.filter(\.isWipeable) }

    /// Entries in the checked traces, as far as they can be counted.
    var total: Int { wipeable.reduce(0) { $0 + (counts[$1] ?? 0) } }

    func read() async {
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }
        for trace in Trace.allCases {
            counts[trace] = await wiper.count(trace)
        }
        hasRead = true
    }

    /// Clears the checked traces now.
    func wipe() async {
        await wipe(wipeable)
    }

    /// Wipes the checked traces when the schedule says it's time, except Finder's lists.
    func wipeIfDue(now: Date = .now) async {
        guard let interval = schedule.interval else { return }
        if let lastWiped, now.timeIntervalSince(lastWiped) < interval { return }
        await wipe(wipeable.subtracting([.finderRecents]))
    }

    /// Checks the schedule now and every half hour while Sammy runs, window or not.
    func startSchedule() {
        guard scheduleTask == nil else { return }
        clipboard.start()
        scheduleTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.wipeIfDue()
                try? await Task.sleep(for: .seconds(30 * 60))
            }
        }
    }

    private func wipe(_ traces: Set<Trace>) async {
        guard !traces.isEmpty, !isWiping else { return }
        isWiping = true
        failed = await wiper.wipe(traces)
        lastWiped = .now
        if isDryRun {
            // Nothing was cleared, so show what a real wipe would leave.
            for trace in traces.subtracting(failed) where counts[trace] != nil { counts[trace] = 0 }
        } else {
            await read()
        }
        isWiping = false
    }
}
