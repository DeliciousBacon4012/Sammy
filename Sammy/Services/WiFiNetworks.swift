import Foundation

/// The Wi-Fi networks this Mac has saved, read with `networksetup` (no password), and
/// forgetting them, which needs an administrator.
nonisolated struct WiFiNetworks: Sendable {
    let commands: any CommandRunning
    let admin: any AdminRunning

    /// The Wi-Fi device, like en0, or nil when the Mac has no Wi-Fi.
    func device() async -> String? {
        guard let output = await commands.run(.networksetup, ["-listallhardwareports"]), output.status == 0 else { return nil }
        return NetworkInterfaces.ports(fromHardwarePorts: output.text).first(where: \.isWiFi)?.device
    }

    /// The saved networks in the order the Mac prefers them, or nil if macOS didn't say.
    func saved(on device: String) async -> [String]? {
        guard let output = await commands.run(.networksetup, ["-listpreferredwirelessnetworks", device]), output.status == 0 else { return nil }
        return Self.names(fromPreferred: output.text)
    }

    /// Forgets each network, all after one password. Returns whether each one went.
    func forget(_ networks: [String], on device: String) async throws -> [Bool] {
        let steps = networks.map { [AdminCommand.forgetWiFi(device: device, network: $0)] }
        let valid = NetworkInterfaces.isDeviceName(device) && networks.allSatisfy(Self.isNetworkName)
        guard valid, !steps.isEmpty else { return networks.map { _ in false } }
        return try await admin.run(steps, prompt: String(localized: "Sammy wants to forget Wi-Fi networks."))
    }

    /// `networksetup` prints a heading, then each network on its own line after a tab.
    static func names(fromPreferred text: String) -> [String] {
        text.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("\t") else { return nil }
            let name = String(line.dropFirst())
            return name.isEmpty ? nil : name
        }
    }

    /// A Wi-Fi name is 1 to 32 bytes, on one line.
    static func isNetworkName(_ name: String) -> Bool {
        (1...32).contains(name.utf8.count) && !name.contains(where: \.isNewline) && !name.contains("\0")
    }
}
