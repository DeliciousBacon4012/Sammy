import Foundation
import Observation

/// Network Identity: each Wi-Fi and Ethernet port's hardware address, with Randomize and
/// Restore. Each change asks for an administrator password, lasts until the Mac restarts, and
/// is read back afterwards, since macOS doesn't always keep a new address. A dry run keeps the
/// new addresses in memory and changes nothing.
@Observable
final class NetworkIdentityModel {
    private(set) var interfaces: [NetworkInterface] = []
    private(set) var hasRead = false
    @ObservationIgnored private var isReading = false
    /// The device being changed, while its administrator batch and read-back run.
    private(set) var changing: String?
    var errorMessage: String?
    /// This Mac's names, which share the screen and the Read Again button.
    let names: NetworkNamesModel
    let dns: EncryptedDNSModel
    /// The model, serial number, hardware UUID, and user's names any app can read.
    private(set) var mac: MacIdentity?

    /// How Randomize makes an address. Kept between launches.
    var style: AddressStyle {
        didSet { defaults.set(style.rawValue, forKey: Keys.style) }
    }

    /// When Wi-Fi gets a new address on its own. Kept between launches.
    var schedule: AddressSchedule {
        didSet {
            defaults.set(schedule.rawValue, forKey: Keys.schedule)
            // Counts from now, so choosing one doesn't ask for the password at once.
            markScheduled()
        }
    }
    /// When the schedule last gave Wi-Fi a new address, or was chosen.
    private(set) var lastScheduled: Date?

    @ObservationIgnored private var scheduleTask: Task<Void, Never>?
    @ObservationIgnored private let commands: any CommandRunning
    @ObservationIgnored private let admin: any AdminRunning
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let isDryRun: Bool
    /// How long macOS gets to settle, and Wi-Fi to rejoin, before the address is read back.
    @ObservationIgnored var verifyDelay: Duration = .seconds(5)
    @ObservationIgnored var makeAddress: (NetworkInterface, AddressStyle) -> String = MACAddress.random
    /// When the Mac started, in seconds since 1970.
    @ObservationIgnored var bootTime: TimeInterval = NetworkIdentityModel.systemBootTime
    /// A dry run's pretend addresses, by device.
    @ObservationIgnored private var pretend: [String: String] = [:]
    /// What a dry run pretended Sammy set, kept out of the defaults.
    @ObservationIgnored private var pretendSet: [String: String] = [:]

    private enum Keys {
        static let style = "network.addressStyle"
        /// The addresses Sammy set, by device, to tell them from Private Wi-Fi Addresses.
        static let setBySammy = "network.setBySammy"
        /// When the Mac started, as those were set.
        static let setBySammyBoot = "network.setBySammyBoot"
        static let schedule = "network.schedule"
        static let lastScheduled = "network.lastScheduled"
        /// When the Mac started, as that was.
        static let lastScheduledBoot = "network.lastScheduledBoot"
    }

    init(commands: any CommandRunning, admin: any AdminRunning, defaults: UserDefaults = .standard, isDryRun: Bool) {
        self.commands = commands
        self.admin = admin
        self.defaults = defaults
        self.isDryRun = isDryRun
        names = NetworkNamesModel(commands: commands, admin: admin, defaults: defaults, isDryRun: isDryRun)
        dns = EncryptedDNSModel(commands: commands, isDryRun: isDryRun)
        style = defaults.string(forKey: Keys.style).flatMap(AddressStyle.init(rawValue:)) ?? .sameMaker
        schedule = defaults.string(forKey: Keys.schedule).flatMap(AddressSchedule.init(rawValue:)) ?? .never
        lastScheduled = defaults.object(forKey: Keys.lastScheduled) as? Date
    }

    /// While an address or a name is changing, nothing else may start: one password at a time.
    var isBusy: Bool { changing != nil || names.isChanging }

    /// Reads every port and the address each uses now, and the names. Adapters that aren't
    /// plugged in are left out.
    func read() async {
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }
        await names.read()
        await dns.read()
        mac = await Self.readMac()
        guard let output = await commands.run(.networksetup, ["-listallhardwareports"]), output.status == 0 else {
            interfaces = []
            hasRead = true
            return
        }
        var found: [NetworkInterface] = []
        for var port in NetworkInterfaces.ports(fromHardwarePorts: output.text) {
            // An adapter that isn't plugged in has no address at all.
            guard let address = await currentAddress(of: port.device) else { continue }
            port.current = address == NetworkInterfaces.hiddenAddress ? nil : address
            found.append(port)
        }
        interfaces = found
        hasRead = true
    }

    func origin(of interface: NetworkInterface) -> AddressOrigin {
        guard let current = interface.current else { return setBySammy[interface.device] == nil ? .hidden : .sammy }
        if current == interface.hardware { return .hardware }
        if setBySammy[interface.device] == current { return .sammy }
        if interface.isWiFi, MACAddress.isLocallyAdministered(current) { return .privateWiFi }
        return .other
    }

    /// When the schedule gives Wi-Fi its next address; at login there's no time to show.
    var nextScheduled: Date? {
        guard let interval = schedule.interval, let lastScheduled else { return nil }
        return lastScheduled.addingTimeInterval(interval)
    }

    /// Gives Wi-Fi a new address when the schedule says it's time. Wi-Fi that's turned off is
    /// left off and skipped; a canceled password waits for the next turn, so it doesn't nag.
    func changeIfDue(now: Date = .now) async {
        let lastBoot = defaults.object(forKey: Keys.lastScheduledBoot) as? Double
        guard schedule.isDue(last: lastScheduled, lastBoot: lastBoot, now: now, bootTime: bootTime), !isBusy else { return }
        markScheduled(now)
        await read()
        guard let wifi = interfaces.first(where: \.isWiFi),
              let power = await commands.run(.networksetup, ["-getairportpower", wifi.device]),
              power.text.contains(": On")
        else { return }
        await randomize(wifi)
    }

    /// Checks the schedule now and every five minutes while Sammy runs, window or not.
    func startSchedule() {
        guard scheduleTask == nil else { return }
        scheduleTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.changeIfDue()
                try? await Task.sleep(for: .seconds(5 * 60))
            }
        }
    }

    private func markScheduled(_ date: Date = .now) {
        lastScheduled = date
        defaults.set(date, forKey: Keys.lastScheduled)
        defaults.set(bootTime, forKey: Keys.lastScheduledBoot)
    }

    /// Gives the interface a new address, made the chosen way.
    func randomize(_ interface: NetworkInterface) async {
        let address = makeAddress(interface, style)
        await change(interface, to: address, prompt: interface.isWiFi
            ? String(localized: "Sammy wants to change the Wi-Fi address.")
            : String(localized: "Sammy wants to change the address of \(interface.name).")) { $0 == address }
    }

    /// The address shown for an interface: the one in use, or, when macOS hides it, the one Sammy set.
    func shownAddress(of interface: NetworkInterface) -> String? {
        interface.current ?? setBySammy[interface.device]
    }

    /// Goes back to the address the interface came with. On Wi-Fi, macOS may then use its
    /// Private Wi-Fi Address again, which counts as restored too.
    func restore(_ interface: NetworkInterface) async {
        let before = shownAddress(of: interface)
        await change(interface, to: interface.hardware, replacing: before, prompt: interface.isWiFi
            ? String(localized: "Sammy wants to restore the Wi-Fi address.")
            : String(localized: "Sammy wants to restore the address of \(interface.name).")) { $0 == interface.hardware || $0 != before }
    }

    private func change(_ interface: NetworkInterface, to address: String, replacing: String? = nil, prompt: String, isKept: (String) -> Bool) async {
        // All of these go into a root script, so they're checked first.
        guard !isBusy, NetworkInterfaces.isDeviceName(interface.device), MACAddress.normalized(address) == address,
              replacing.map({ MACAddress.normalized($0) == $0 }) ?? true
        else { return }
        changing = interface.device
        defer { changing = nil }
        let command = AdminCommand.macAddress(device: interface.device, address: address, isWiFi: interface.isWiFi, replaces: replacing)
        do {
            guard try await admin.run([[command]], prompt: prompt).first == true else {
                errorMessage = notKept(interface)
                return
            }
        } catch {
            // Canceling the password dialog changes nothing, which needs no message.
            if (error as? AdminError) != .canceled { errorMessage = error.localizedDescription }
            return
        }
        remember(address == interface.hardware ? nil : address, for: interface.device)
        if isDryRun {
            pretend[interface.device] = address
        } else {
            try? await Task.sleep(for: verifyDelay)
        }
        await read()
        // When macOS hides the address, the check in the administrator's step is the one that counts.
        if let now = interfaces.first(where: { $0.device == interface.device })?.current, !isKept(now) {
            errorMessage = notKept(interface)
        }
    }

    /// Why a change didn't count. On Wi-Fi, macOS may have put its own address back, or hidden
    /// the address even from the administrator, so the change can't be confirmed.
    private func notKept(_ interface: NetworkInterface) -> String {
        interface.isWiFi
            ? String(localized: "macOS didn't keep the new Wi-Fi address, or hid it so Sammy couldn't confirm it. On Apple silicon, Private Wi-Fi Address set to Rotating, in each network's Details in Wi-Fi settings, changes it reliably and without a password.")
            : String(localized: "macOS didn't keep the new address for \(interface.name), or hid it so Sammy couldn't confirm it.")
    }

    /// The addresses Sammy set since the Mac started; a restart puts every address back.
    private var setBySammy: [String: String] {
        if isDryRun { return pretendSet }
        guard abs(defaults.double(forKey: Keys.setBySammyBoot) - bootTime) < 2 else { return [:] }
        return defaults.dictionary(forKey: Keys.setBySammy) as? [String: String] ?? [:]
    }

    private func remember(_ address: String?, for device: String) {
        var stored = setBySammy
        stored[device] = address
        if isDryRun {
            pretendSet = stored
        } else {
            defaults.set(stored, forKey: Keys.setBySammy)
            defaults.set(bootTime, forKey: Keys.setBySammyBoot)
        }
    }

    @concurrent private static func readMac() async -> MacIdentity { MacIdentity.read() }

    static var systemBootTime: TimeInterval {
        var time = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 else { return 0 }
        return TimeInterval(time.tv_sec)
    }

    /// The address `ifconfig` gives, which may be macOS's stand-in for a hidden one, or nil when the device isn't there.
    private func currentAddress(of device: String) async -> String? {
        guard let output = await commands.run(.ifconfig, [device, "ether"]), output.status == 0,
              let address = NetworkInterfaces.current(fromIfconfig: output.text)
        else { return nil }
        return pretend[device] ?? address
    }
}
