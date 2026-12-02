import AppKit
import Foundation
import Observation
import OSLog

/// A running process with what Sammy makes of it.
nonisolated struct RunningProcess: Identifiable, Hashable, Sendable {
    var id: pid_t { pid }
    var pid: pid_t
    var name: String
    var path: String?
    var parent: pid_t
    var parentName: String
    var user: String
    var isMine: Bool
    var started: Date?
    /// Percent of one core over the last few seconds; nil for other users' processes.
    var cpu: Double?
    var memory: UInt64?
    /// Bytes a second, over the last few seconds; nil when it has no network connections.
    var receiving: Double?
    var sending: Double?
    var signer = CodeSigner()
    var rules: [SuspicionRule] = []

    var isSerious: Bool { rules.contains(where: \.isSerious) }

    /// The outermost app it belongs to, for its icon.
    var appPath: String? {
        guard let path, let range = path.range(of: ".app/") else { return path?.hasSuffix(".app") == true ? path : nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    // Sort keys for the table, which can't sort optionals.
    var cpuKey: Double { cpu ?? -1 }
    var memoryKey: UInt64 { memory ?? 0 }
    var networkKey: Double { (receiving ?? 0) + (sending ?? 0) }
    var signerKey: String { signer.isApple ? "Apple" : signer.developer ?? signer.teamID ?? "" }
}

/// Security › Processes: every process with who signed it, what started it, and what it
/// uses, sampled every three seconds while the page is open. Processes that break a rule are
/// flagged, and your own can be quit.
@Observable
final class ProcessesModel {
    enum Filter: String, CaseIterable, Identifiable {
        case all, mine, flagged
        var id: Self { self }
        var title: String {
            switch self {
            case .all: String(localized: "All")
            case .mine: String(localized: "Mine")
            case .flagged: String(localized: "Worth a Look")
            }
        }
    }

    private(set) var processes: [RunningProcess] = []
    private(set) var hasRead = false
    var filter: Filter = .all
    var search = ""
    var errorMessage: String?

    @ObservationIgnored private let commands: any CommandRunning
    @ObservationIgnored private let isDryRun: Bool
    @ObservationIgnored private let read: @Sendable () -> [ProcessList.Sample]
    @ObservationIgnored private let judge: @Sendable (String) -> (CodeSigner, Bool?)?
    @ObservationIgnored private let exists: (String) -> Bool
    @ObservationIgnored private var sampling: Task<Void, Never>?
    @ObservationIgnored private var judged: [String: (signer: CodeSigner, notarized: Bool?)?] = [:]
    @ObservationIgnored private var last: (at: ContinuousClock.Instant, cpu: [pid_t: UInt64], network: [pid_t: (received: UInt64, sent: UInt64)])?

    init(commands: any CommandRunning = ProcessRunner(), isDryRun: Bool,
         read: @escaping @Sendable () -> [ProcessList.Sample] = ProcessList.read,
         judge: @escaping @Sendable (String) -> (CodeSigner, Bool?)? = ProcessesModel.judge,
         exists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        self.commands = commands
        self.exists = exists
        self.isDryRun = isDryRun
        self.read = read
        self.judge = judge
    }

    /// Who signed a program, and whether Apple notarized it when someone else did. Nil when
    /// the program can't be read (root's, mostly), so nothing can be said about it.
    nonisolated static func judge(_ path: String) -> (CodeSigner, Bool?)? {
        guard FileManager.default.isReadableFile(atPath: path) || !FileManager.default.fileExists(atPath: path) else { return nil }
        let url = URL(fileURLWithPath: path)
        let signer = CodeSigner.read(url)
        let notarized = signer.isSigned && !signer.isApple ? Notarization.check(url) : nil
        return (signer, notarized)
    }

    var shown: [RunningProcess] {
        processes.filter { process in
            switch filter {
            case .all: true
            case .mine: process.isMine
            case .flagged: !process.rules.isEmpty
            }
        }
        .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || ($0.path?.localizedCaseInsensitiveContains(search) ?? false) || String($0.pid) == search }
    }

    var flaggedCount: Int { processes.filter { !$0.rules.isEmpty }.count }
    var totalCPU: Double { processes.compactMap(\.cpu).reduce(0, +) }

    /// Samples now and every three seconds until `stop()`.
    func start() {
        guard sampling == nil else { return }
        sampling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sample()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func stop() {
        sampling?.cancel()
        sampling = nil
        last = nil
    }

    func sample() async {
        async let network = commands.run(.nettop, ["-P", "-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"])
        let samples = await Self.readOff(read)
        let traffic = ProcessList.network(fromNettop: await network?.text ?? "")
        let fresh = Set(samples.compactMap(\.path)).subtracting(judged.keys)
        if !fresh.isEmpty {
            for (path, result) in await Self.judgeOff(Array(fresh), judge: judge) { judged[path] = result }
        }
        let now = ContinuousClock.now
        let seconds = last.map { Double((now - $0.at).components.seconds) + Double((now - $0.at).components.attoseconds) / 1e18 } ?? 0
        let me = getuid()
        let names = Dictionary(samples.map { ($0.pid, $0.name) }, uniquingKeysWith: { first, _ in first })
        var users: [uid_t: String] = [:]
        processes = samples.map { sample in
            var process = RunningProcess(pid: sample.pid, name: sample.name, path: sample.path, parent: sample.parent,
                                         parentName: sample.parent == 0 ? "kernel" : names[sample.parent] ?? String(sample.parent),
                                         user: users[sample.uid] ?? { let name = ProcessList.userName(sample.uid); users[sample.uid] = name; return name }(),
                                         isMine: sample.uid == me, started: sample.started, memory: sample.memory)
            if let time = sample.cpuTime, let before = last?.cpu[sample.pid], seconds > 0, time >= before {
                process.cpu = Double(time - before) / (seconds * 1e9) * 100
            } else if sample.cpuTime != nil {
                process.cpu = 0
            }
            if let now = traffic[sample.pid] {
                let before = last?.network[sample.pid]
                process.receiving = seconds > 0 ? Double(now.received &- (before?.received ?? now.received)) / seconds : 0
                process.sending = seconds > 0 ? Double(now.sent &- (before?.sent ?? now.sent)) / seconds : 0
                if (process.receiving ?? 0) < 0 || (process.receiving ?? 0) > 1e12 { process.receiving = 0 }
                if (process.sending ?? 0) < 0 || (process.sending ?? 0) > 1e12 { process.sending = 0 }
            }
            if let path = sample.path, let judgment = judged[path] ?? nil, sample.pid != getpid() {
                process.signer = judgment.signer
                process.rules = Self.rules(path: path, signer: judgment.signer, notarized: judgment.notarized, exists: exists)
            }
            return process
        }
        last = (now, Dictionary(samples.compactMap { sample in sample.cpuTime.map { (sample.pid, $0) } }, uniquingKeysWith: { first, _ in first }), traffic)
        hasRead = true
    }

    /// The rules a running program breaks. Apple's own break none.
    nonisolated static func rules(path: String, signer: CodeSigner, notarized: Bool?, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [SuspicionRule] {
        guard !signer.isApple else { return [] }
        var rules: [SuspicionRule] = []
        if !exists(path) { rules.append(.deletedProgram) }
        if signer.isAdHoc { rules.append(.adHoc) } else if !signer.isSigned { rules.append(.notSigned) }
        if SuspicionRules.isHiddenOrTemporary(path) { rules.append(.hiddenPlace) }
        if notarized == false { rules.append(.notNotarized) }
        return rules
    }

    @concurrent private static func readOff(_ read: @Sendable () -> [ProcessList.Sample]) async -> [ProcessList.Sample] {
        read()
    }

    @concurrent private static func judgeOff(_ paths: [String], judge: @Sendable (String) -> (CodeSigner, Bool?)?) async -> [(String, (signer: CodeSigner, notarized: Bool?)?)] {
        paths.map { path in (path, judge(path).map { (signer: $0.0, notarized: $0.1) }) }
    }

    /// Whether Sammy could read who signed this process's program.
    func wasJudged(_ process: RunningProcess) -> Bool {
        process.path.map { judged[$0].map { $0 != nil } ?? false } ?? false
    }

    /// Whether Quit can ask this one to quit: yours, and not Sammy.
    func canQuit(_ process: RunningProcess) -> Bool {
        process.isMine && process.pid != getpid()
    }

    /// Asks a process to quit (an app quits the way it would from its menu), or makes it stop.
    func quit(_ process: RunningProcess, force: Bool) {
        guard canQuit(process) else { return }
        if isDryRun {
            Log.app.info("Dry run: would \(force ? "force quit" : "quit", privacy: .public) \(process.name, privacy: .public) (\(process.pid))")
            return
        }
        if let app = NSRunningApplication(processIdentifier: process.pid) {
            _ = force ? app.forceTerminate() : app.terminate()
        } else if kill(process.pid, force ? SIGKILL : SIGTERM) != 0 {
            errorMessage = String(localized: "\(process.name) couldn't be stopped: \(String(cString: strerror(errno)))")
        }
    }
}
