import Foundation

/// One change that needs root, described as data rather than text, so the history can keep it
/// and the script is built only from known programs with checked values.
nonisolated enum AdminCommand: Hashable, Sendable, Codable {
    /// Writes a key in a system preferences file, or removes it when the value is nil.
    case systemDefault(path: String, key: String, value: Value?)
    case firewall(Bool)
    case stealthMode(Bool)
    /// Muted means no chime at startup.
    case startupMute(Bool)
    case wakeForNetwork(Bool)
    case remoteLogin(Bool)
    /// The name people see, and the name on the local network (letters, digits, hyphens).
    case computerName(String, localHostName: String)
    case deleteApp(AppleApp)
    /// Gatekeeper's check of apps before they open.
    case gatekeeper(Bool)
    /// Wi-Fi's DNS servers; empty goes back to the router's.
    case wifiDNS([String])

    /// The program and its arguments. Paths and values come from the catalog or are checked first.
    var arguments: [[String]] {
        switch self {
        case .systemDefault(let path, let key, let value):
            guard let value else { return [["/usr/bin/defaults", "delete", path, key]] }
            return [["/usr/bin/defaults", "write", path, key] + Self.typed(value)]
        case .firewall(let on):
            return [[Tool.socketfilterfw.rawValue, "--setglobalstate", on ? "on" : "off"]]
        case .stealthMode(let on):
            return [[Tool.socketfilterfw.rawValue, "--setstealthmode", on ? "on" : "off"]]
        case .startupMute(let muted):
            return [muted ? [Tool.nvram.rawValue, "StartupMute=%01"] : [Tool.nvram.rawValue, "-d", "StartupMute"]]
        case .wakeForNetwork(let on):
            return [[Tool.pmset.rawValue, "-a", "womp", on ? "1" : "0"]]
        case .remoteLogin(let on):
            return [["/usr/sbin/systemsetup", "-f", "-setremotelogin", on ? "on" : "off"]]
        case .computerName(let name, let localHostName):
            return [[Tool.scutil.rawValue, "--set", "ComputerName", name], [Tool.scutil.rawValue, "--set", "LocalHostName", localHostName]]
        case .deleteApp(let app):
            return [["/bin/rm", "-rf"] + app.paths]
        case .gatekeeper(let on):
            return [[Tool.spctl.rawValue, on ? "--master-enable" : "--master-disable"]]
        case .wifiDNS(let servers):
            return [[Tool.networksetup.rawValue, "-setdnsservers", "Wi-Fi"] + (servers.isEmpty ? ["Empty"] : servers)]
        }
    }

    /// DNS addresses from what someone typed: IPv4 or IPv6, separated by spaces or commas.
    /// Nil when any of it isn't an address.
    static func dnsAddresses(from text: String) -> [String]? {
        let parts = text.split(whereSeparator: { $0 == " " || $0 == "," || $0.isNewline }).map(String.init)
        guard parts.allSatisfy(isAddress) else { return nil }
        return parts
    }

    static func isAddress(_ text: String) -> Bool {
        var v4 = in_addr()
        var v6 = in6_addr()
        return inet_pton(AF_INET, text, &v4) == 1 || inet_pton(AF_INET6, text, &v6) == 1
    }

    private static func typed(_ value: Value) -> [String] {
        switch value {
        case .bool(let on): ["-bool", on ? "true" : "false"]
        case .int(let number): ["-int", String(number)]
        case .double(let number): ["-float", String(number)]
        case .string(let text): ["-string", text]
        case .strings(let list): ["-array"] + list
        }
    }

    /// A name macOS accepts on the local network: "Jane's MacBook Pro" becomes "Janes-MacBook-Pro".
    static func localHostName(from name: String) -> String {
        let allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128)))
        var result = ""
        for scalar in name.unicodeScalars {
            if allowed.contains(scalar) {
                result.unicodeScalars.append(scalar)
            } else if scalar == " " || scalar == "-" || scalar == "_" || scalar == "." {
                if !result.hasSuffix("-") { result += "-" }
            }
        }
        return String(result.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(63))
    }
}

/// Builds the one script an admin batch runs, and reads back which steps worked.
///
/// Each step is one setting's commands, run in order; a step that fails doesn't stop the rest.
/// The script prints SAMMY_OK or SAMMY_FAIL with each step's number.
nonisolated enum AdminScript {
    static func shell(_ steps: [[AdminCommand]]) -> String {
        steps.enumerated().map { index, commands in
            let line = commands.flatMap(\.arguments).map { $0.map(quoted).joined(separator: " ") + " >/dev/null 2>&1" }.joined(separator: " && ")
            return "if \(line); then echo SAMMY_OK \(index); else echo SAMMY_FAIL \(index); fi"
        }
        .joined(separator: "\n")
    }

    /// AppleScript that runs the shell script as root, after one administrator password dialog.
    static func appleScript(shell: String, prompt: String) -> String {
        "do shell script \"\(escaped(shell))\" with prompt \"\(escaped(prompt))\" with administrator privileges"
    }

    /// Which steps worked. A step with no answer counts as failed.
    static func results(_ output: String, count: Int) -> [Bool] {
        var results = Array(repeating: false, count: count)
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ")
            if parts.count == 2, parts[0] == "SAMMY_OK", let index = Int(parts[1]), results.indices.contains(index) {
                results[index] = true
            }
        }
        return results
    }

    /// Single quotes keep the shell from reading anything inside; a quote within is closed, escaped, and reopened.
    static func quoted(_ argument: String) -> String {
        "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
