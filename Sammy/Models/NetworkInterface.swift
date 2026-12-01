import Foundation

/// A Wi-Fi or Ethernet port and the hardware address it goes by on a network.
nonisolated struct NetworkInterface: Identifiable, Hashable, Sendable {
    /// What System Settings calls it, like "Wi-Fi" or "USB 10/100/1000 LAN".
    let name: String
    /// Its BSD name, like "en0".
    let device: String
    /// The address it came with.
    let hardware: String
    /// The address it uses now, or nil when macOS hides it from apps.
    var current: String?

    var id: String { device }
    var isWiFi: Bool { name == "Wi-Fi" || name == "AirPort" }
}

/// Where an interface's current address comes from.
nonisolated enum AddressOrigin: Hashable, Sendable {
    case hardware
    /// macOS doesn't show apps the address in use.
    case hidden
    /// macOS's Private Wi-Fi Address for the network it's on.
    case privateWiFi
    case sammy
    /// Changed by something else, like another app or Terminal.
    case other
}

/// How Randomize makes a new address.
nonisolated enum AddressStyle: String, CaseIterable, Identifiable, Sendable {
    /// Keeps the first half, which names who made the hardware, so the Mac still looks like what it is.
    case sameMaker
    /// Made up entirely, marked as locally assigned like Private Wi-Fi Addresses are.
    case random

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sameMaker: String(localized: "Same Maker")
        case .random: String(localized: "Random")
        }
    }
}

/// When Sammy gives Wi-Fi a new address on its own, while it's open. Each change still asks
/// for the administrator password, since Sammy has no helper running as root.
nonisolated enum AddressSchedule: String, CaseIterable, Identifiable, Sendable {
    case never
    /// Once each time the Mac starts, which puts the address back anyway.
    case atLogin
    case every2Hours
    case every4Hours
    case every8Hours

    var id: String { rawValue }

    var title: String {
        switch self {
        case .never: String(localized: "Never")
        case .atLogin: String(localized: "At Login")
        case .every2Hours: String(localized: "Every 2 Hours")
        case .every4Hours: String(localized: "Every 4 Hours")
        case .every8Hours: String(localized: "Every 8 Hours")
        }
    }

    var interval: TimeInterval? {
        switch self {
        case .never, .atLogin: nil
        case .every2Hours: 2 * 3600
        case .every4Hours: 4 * 3600
        case .every8Hours: 8 * 3600
        }
    }

    /// Whether a new address is due. A restart puts the hardware address back, so the first
    /// check after one is due; otherwise the interval counts from the last change.
    func isDue(last: Date?, lastBoot: TimeInterval?, now: Date, bootTime: TimeInterval) -> Bool {
        guard self != .never else { return false }
        guard let last, let lastBoot, abs(lastBoot - bootTime) < 2 else { return true }
        guard let interval else { return false }
        return now.timeIntervalSince(last) >= interval
    }
}

nonisolated enum MACAddress {
    /// "aa:bb:cc:dd:ee:ff" in lowercase, or nil when the text isn't one.
    static func normalized(_ text: String) -> String? {
        let parts = text.lowercased().split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 6 else { return nil }
        var bytes: [String] = []
        for part in parts {
            guard (1...2).contains(part.count), let byte = UInt8(part, radix: 16) else { return nil }
            bytes.append(String(format: "%02x", byte))
        }
        return bytes.joined(separator: ":")
    }

    /// Set by software rather than burned in by the maker, as Private Wi-Fi Addresses are.
    static func isLocallyAdministered(_ address: String) -> Bool {
        guard let first = address.split(separator: ":").first, let byte = UInt8(first, radix: 16) else { return false }
        return byte & 0x02 != 0
    }

    /// A new address for an interface, never the one it has or came with.
    static func random(for interface: NetworkInterface, style: AddressStyle) -> String {
        var generator = SystemRandomNumberGenerator()
        return random(for: interface, style: style, using: &generator)
    }

    static func random(for interface: NetworkInterface, style: AddressStyle, using generator: inout some RandomNumberGenerator) -> String {
        let maker = interface.hardware.split(separator: ":").prefix(3).compactMap { UInt8($0, radix: 16) }
        while true {
            var bytes = (0..<6).map { _ in UInt8.random(in: 0...255, using: &generator) }
            if style == .sameMaker, maker.count == 3 {
                bytes.replaceSubrange(0..<3, with: maker)
            } else {
                // Locally assigned (bit 1) and sent to one device, not a group (bit 0 clear).
                bytes[0] = (bytes[0] | 0x02) & 0xFE
            }
            let address = bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
            if address != interface.hardware, address != interface.current, address != NetworkInterfaces.hiddenAddress { return address }
        }
    }
}

/// Reads ports and addresses from `networksetup` and `ifconfig`.
nonisolated enum NetworkInterfaces {
    /// What macOS shows an app instead of the Wi-Fi address in use.
    static let hiddenAddress = "02:00:00:00:00:00"

    /// Wi-Fi and Ethernet ports from `networksetup -listallhardwareports`. Thunderbolt Bridge,
    /// iPhone USB, Bluetooth, and the Mac's own internal adapters aren't listed.
    static func ports(fromHardwarePorts text: String) -> [NetworkInterface] {
        var ports: [NetworkInterface] = []
        var name: String?
        var device: String?
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("Hardware Port:") {
                name = value(of: line)
                device = nil
            } else if line.hasPrefix("Device:") {
                device = value(of: line)
            } else if line.hasPrefix("Ethernet Address:"), let name, let device,
                      let hardware = MACAddress.normalized(value(of: line)), isListed(name: name, device: device) {
                ports.append(NetworkInterface(name: name, device: device, hardware: hardware))
            }
        }
        // Wi-Fi first, as System Settings lists it.
        return ports.filter(\.isWiFi) + ports.filter { !$0.isWiFi }
    }

    /// The address in `ifconfig <device> ether` output.
    static func current(fromIfconfig text: String) -> String? {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("ether ") }
            .flatMap { MACAddress.normalized(String($0.dropFirst("ether ".count)).split(separator: " ").first.map(String.init) ?? "") }
    }

    /// A device name `ifconfig` can be given safely: "en" and a number.
    static func isDeviceName(_ text: String) -> Bool {
        text.hasPrefix("en") && text.count > 2 && text.dropFirst(2).allSatisfy(\.isASCII) && text.dropFirst(2).allSatisfy(\.isNumber)
    }

    private static func isListed(name: String, device: String) -> Bool {
        guard isDeviceName(device) else { return false }
        if name.hasPrefix("Thunderbolt") || name == "iPhone USB" || name.hasPrefix("Bluetooth") { return false }
        // Apple silicon Macs list their internal adapters this way; System Settings doesn't show them.
        if name.hasPrefix("Ethernet Adapter (") { return false }
        return true
    }

    private static func value(of line: String) -> String {
        line.split(separator: ":", maxSplits: 1).dropFirst().first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }
}
