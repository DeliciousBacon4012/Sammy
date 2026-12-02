import Foundation
import Observation
import OSLog

/// One program's traffic with one server on one day.
nonisolated struct TrafficRecord: Codable, Hashable, Sendable {
    var day: Date
    /// The app (its outermost .app) or the program.
    var program: String
    var address: String
    var port: Int
    /// What the address's owner calls it, when it says.
    var name: String?
    var received: UInt64
    var sent: UInt64
    var lastSeen: Date

    var key: String { "\(day.timeIntervalSince1970) \(program) \(address) \(port)" }
}

/// Settings › Network Watch: about every ten seconds while Sammy runs, which internet servers
/// each app is connected to and how much it sent and received, kept on this Mac for a week.
/// What It Does reads it to say which servers an app talked to.
///
/// It sees addresses and byte counts, not what's sent: reading traffic needs a network filter,
/// which Apple allows only for paid Developer ID apps.
@Observable
final class NetworkWatchModel {
    /// The servers one app talked to, by name, biggest first.
    struct Talk: Identifiable, Hashable, Sendable {
        var name: String
        var received: UInt64
        var sent: UInt64
        var isTracking: Bool
        var lastSeen: Date
        var id: String { name }
        var total: UInt64 { received + sent }
    }

    static let dayChoices = [1, 7, 30]

    var isOn: Bool {
        didSet {
            guard isOn != oldValue else { return }
            defaults.set(isOn, forKey: Keys.on)
            if isOn { start() } else { stop() }
        }
    }
    var historyDays: Int {
        didSet {
            defaults.set(historyDays, forKey: Keys.days)
            prune()
        }
    }
    /// Leaves out Apple's own programs that aren't apps (apsd, mDNSResponder, and the like).
    var ignoresAppleBackground: Bool {
        didSet { defaults.set(ignoresAppleBackground, forKey: Keys.ignoresApple) }
    }

    private(set) var records: [TrafficRecord] = []
    private(set) var hasLoaded = false

    @ObservationIgnored private let commands: any CommandRunning
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isApple: @Sendable (String) -> Bool
    @ObservationIgnored private let program: @Sendable (pid_t) -> String?
    @ObservationIgnored private let lookUp: @Sendable (String) async -> String?
    @ObservationIgnored private let resolve: @Sendable (String) async -> [String]
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let interval: Duration
    /// Each connection's byte counts at the last sample; nil before the first.
    @ObservationIgnored private var last: [String: (received: UInt64, sent: UInt64)]?
    @ObservationIgnored private var names: [String: String?] = [:]
    @ObservationIgnored private var apple: [String: Bool] = [:]
    @ObservationIgnored private var index: [String: Int] = [:]
    /// Addresses each host stood for when last looked up, kept ten minutes.
    @ObservationIgnored private var resolvedHosts: [String: (at: Date, addresses: [String])] = [:]
    @ObservationIgnored private var sampling: Task<Void, Never>?
    @ObservationIgnored private var savedAt: Date?
    @ObservationIgnored private var isDirty = false

    private enum Keys {
        static let on = "networkWatch.isOn"
        static let days = "networkWatch.days"
        static let ignoresApple = "networkWatch.ignoresApple"
    }

    static let liveFile = URL.applicationSupportDirectory.appendingPathComponent("Sammy/Network History.json")
    static let dryRunFile = FileManager.default.temporaryDirectory.appendingPathComponent("Sammy Dry Run Network History.json")
    /// The most records kept; the oldest go first.
    static let maxRecords = 50_000

    init(commands: any CommandRunning = ProcessRunner(), file: URL, defaults: UserDefaults = .standard,
         isApple: @escaping @Sendable (String) -> Bool = NetworkWatchModel.isAppleProgram,
         program: @escaping @Sendable (pid_t) -> String? = NetworkTraffic.program(of:),
         lookUp: @escaping @Sendable (String) async -> String? = NetworkTraffic.name(of:),
         resolve: @escaping @Sendable (String) async -> [String] = NetworkTraffic.addresses(of:),
         now: @escaping () -> Date = Date.init, interval: Duration = .seconds(10)) {
        self.commands = commands
        self.file = file
        self.defaults = defaults
        self.isApple = isApple
        self.program = program
        self.lookUp = lookUp
        self.resolve = resolve
        self.now = now
        self.interval = interval
        isOn = defaults.object(forKey: Keys.on) as? Bool ?? true
        let days = defaults.integer(forKey: Keys.days)
        historyDays = Self.dayChoices.contains(days) ? days : 7
        ignoresAppleBackground = defaults.object(forKey: Keys.ignoresApple) as? Bool ?? true
    }

    nonisolated static func isAppleProgram(_ path: String) -> Bool {
        CodeSigner.read(URL(fileURLWithPath: path)).isApple
    }

    // MARK: Recording

    /// Reads the history, then samples now and every ten seconds until `stop()`. Does nothing
    /// while off.
    func start() {
        guard isOn, sampling == nil else { return }
        sampling = Task { [weak self] in
            await self?.load()
            while !Task.isCancelled {
                await self?.sample()
                guard let interval = self?.interval else { return }
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stop() {
        sampling?.cancel()
        sampling = nil
        last = nil
        save(force: true)
    }

    /// Reads the saved history once.
    func load() async {
        guard !hasLoaded else { return }
        let loaded = await Self.read(file)
        // Anything recorded while it loaded comes after.
        records = loaded + records
        for record in loaded where record.name != nil { names[record.address] = .some(record.name) }
        hasLoaded = true
        prune()
    }

    /// One sample: adds what each app sent and received since the last one. The first sample
    /// only notes where every connection stands, so traffic from before Sammy opened isn't
    /// counted as new.
    func sample() async {
        guard let text = await commands.run(.nettop, NetworkTraffic.arguments)?.text else { return }
        let connections = await Self.parse(text)
        // Whole seconds, which read back from the file the same.
        let date = Date(timeIntervalSince1970: now().timeIntervalSince1970.rounded())
        let day = Calendar.current.startOfDay(for: date)
        let before = last
        var counts: [String: (received: UInt64, sent: UInt64)] = [:]
        var owners: [pid_t: String?] = [:]
        var fresh: [(program: String, connection: NetworkTraffic.Connection, received: UInt64, sent: UInt64)] = []
        for connection in connections where NetworkTraffic.isInternet(connection.address) {
            counts[connection.key] = (connection.received, connection.sent)
            guard let before else { continue }
            let previous = before[connection.key]
            // A count that went down means a new connection reused the same ports.
            let received = previous.map { connection.received >= $0.received ? connection.received - $0.received : connection.received } ?? connection.received
            let sent = previous.map { connection.sent >= $0.sent ? connection.sent - $0.sent : connection.sent } ?? connection.sent
            guard received > 0 || sent > 0 else { continue }
            if owners[connection.pid] == nil {
                owners[connection.pid] = .some(program(connection.pid).map(NetworkTraffic.owner(ofProgram:)))
            }
            guard let owner = owners[connection.pid] ?? nil else { continue }
            fresh.append((owner, connection, received, sent))
        }
        last = counts
        guard !fresh.isEmpty else { return }

        if ignoresAppleBackground {
            let unjudged = Set(fresh.map(\.program)).filter { !$0.hasSuffix(".app") && apple[$0] == nil }
            if !unjudged.isEmpty {
                for (path, isApple) in await Self.judge(Array(unjudged), isApple) { apple[path] = isApple }
            }
        }
        for item in fresh {
            if ignoresAppleBackground, !item.program.hasSuffix(".app"), apple[item.program] == true { continue }
            add(TrafficRecord(day: day, program: item.program, address: item.connection.address, port: item.connection.port,
                              name: names[item.connection.address] ?? nil, received: item.received, sent: item.sent, lastSeen: date))
        }
        await lookUpNames()
        prune()
        save(force: false)
    }

    private func add(_ record: TrafficRecord) {
        if let at = index[record.key] {
            records[at].received += record.received
            records[at].sent += record.sent
            records[at].lastSeen = record.lastSeen
        } else {
            index[record.key] = records.count
            records.append(record)
        }
        isDirty = true
    }

    /// Asks for the names of up to 16 new addresses at a time.
    private func lookUpNames() async {
        var unknown: [String] = []
        var seen = Set<String>()
        for record in records where names[record.address] == nil && seen.insert(record.address).inserted {
            unknown.append(record.address)
            if unknown.count == 16 { break }
        }
        guard !unknown.isEmpty else { return }
        let lookUp = self.lookUp
        let found = await withTaskGroup(of: (String, String?).self) { group in
            for address in unknown { group.addTask { (address, await lookUp(address)) } }
            var found: [(String, String?)] = []
            for await item in group { found.append(item) }
            return found
        }
        for (address, name) in found { names[address] = .some(name) }
        for at in records.indices where records[at].name == nil {
            if let name = names[records[at].address] ?? nil { records[at].name = name }
        }
    }

    /// Drops days older than the history keeps, and the oldest past the limit.
    func prune() {
        let today = Calendar.current.startOfDay(for: now())
        let cutoff = Calendar.current.date(byAdding: .day, value: -(historyDays - 1), to: today) ?? today
        let count = records.count
        records.removeAll { $0.day < cutoff }
        if records.count > Self.maxRecords {
            records = Array(records.sorted { $0.lastSeen > $1.lastSeen }.prefix(Self.maxRecords))
        }
        if records.count != count || index.count != records.count {
            index = Dictionary(records.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first })
            isDirty = isDirty || records.count != count
        }
    }

    /// Forgets everything recorded.
    func clear() {
        records = []
        index = [:]
        isDirty = true
        save(force: true)
    }

    /// Writes the history at most once a minute, or now.
    func save(force: Bool) {
        guard isDirty, hasLoaded else { return }
        let date = now()
        if !force, let savedAt, date.timeIntervalSince(savedAt) < 60 { return }
        savedAt = date
        isDirty = false
        let records = records, file = file
        Task { await Self.write(records, to: file) }
    }

    /// Writes the history now, on this thread, as Sammy quits: always, since a save started
    /// in the background may not have finished.
    func saveBeforeQuitting() {
        guard hasLoaded else { return }
        isDirty = false
        Self.writeNow(records, to: file)
    }

    // MARK: Reading

    var appCount: Int { Set(records.map(\.program)).count }
    var serverCount: Int { Set(records.map(\.address)).count }
    var totalBytes: UInt64 { records.reduce(0) { $0 + $1.received + $1.sent } }
    var oldestDay: Date? { records.map(\.day).min() }

    /// The servers an app talked to, by name. Addresses are named from the hosts written into
    /// the app's code when one of them stands for that address now, else by the name the
    /// address's owner gives it, as its site ("amazonaws.com"), else by the address.
    func talks(for app: URL, codeHosts: [String]) async -> [Talk] {
        let path = app.path
        let mine = records.filter { $0.program == path }
        guard !mine.isEmpty else { return [] }
        let addresses = Set(mine.map(\.address))
        let resolve = self.resolve
        let date = now()
        let hosts = Array(codeHosts.prefix(120))
        let stale = hosts.filter { host in resolvedHosts[host].map { date.timeIntervalSince($0.at) > 600 } ?? true }
        let fresh = await withTaskGroup(of: (String, [String]).self) { group in
            for host in stale { group.addTask { (host, await resolve(host)) } }
            var fresh: [(String, [String])] = []
            for await item in group { fresh.append(item) }
            return fresh
        }
        for (host, list) in fresh { resolvedHosts[host] = (date, list) }
        // The first host in the app's own order wins an address several stand for.
        var known: [String: String] = [:]
        for host in hosts {
            guard let list = resolvedHosts[host]?.addresses else { continue }
            for address in list where addresses.contains(address) && known[address] == nil { known[address] = host }
        }
        var talks: [String: Talk] = [:]
        for record in mine {
            let host = known[record.address] ?? record.name
            let name = known[record.address] ?? record.name.map(Self.siteName) ?? record.address
            var talk = talks[name] ?? Talk(name: name, received: 0, sent: 0, isTracking: false, lastSeen: record.lastSeen)
            talk.received += record.received
            talk.sent += record.sent
            talk.isTracking = talk.isTracking || host.map(AppIntelligence.isTracking) == true
            talk.lastSeen = max(talk.lastSeen, record.lastSeen)
            talks[name] = talk
        }
        return talks.values.sorted { $0.total != $1.total ? $0.total > $1.total : $0.name < $1.name }
    }

    /// A reverse name as its site, with the company for the big hosting ones.
    nonisolated static func siteName(_ name: String) -> String {
        let site = AppIntelligence.site(of: name)
        let providers = ["1e100.net": "Google", "googleusercontent.com": "Google Cloud", "amazonaws.com": "Amazon Web Services",
                         "cloudfront.net": "Amazon CloudFront", "akamaitechnologies.com": "Akamai", "akamaiedge.net": "Akamai",
                         "fastly.net": "Fastly", "azure.com": "Microsoft Azure", "msedge.net": "Microsoft", "fbcdn.net": "Meta",
                         "facebook.com": "Meta", "linode.com": "Akamai Linode", "hetzner.com": "Hetzner", "your-server.de": "Hetzner",
                         "digitalocean.com": "DigitalOcean", "ovh.net": "OVH"]
        return providers[site].map { "\($0) (\(site))" } ?? site
    }

    // MARK: Off the main thread

    @concurrent private static func parse(_ text: String) async -> [NetworkTraffic.Connection] {
        NetworkTraffic.connections(fromNettop: text)
    }

    @concurrent private static func judge(_ paths: [String], _ isApple: @Sendable (String) -> Bool) async -> [(String, Bool)] {
        paths.map { ($0, isApple($0)) }
    }

    @concurrent private static func read(_ file: URL) async -> [TrafficRecord] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? decoder.decode([TrafficRecord].self, from: data)) ?? []
    }

    @concurrent private static func write(_ records: [TrafficRecord], to file: URL) async {
        writeNow(records, to: file)
    }

    nonisolated private static func writeNow(_ records: [TrafficRecord], to file: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(records).write(to: file, options: .atomic)
        } catch {
            Log.app.error("Couldn't save the network history: \(error.localizedDescription, privacy: .public)")
        }
    }
}
