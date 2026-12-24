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
    /// The Unix hostname, which the shell and some network tools show.
    case hostName(String)
    case deleteApp(AppleApp)
    /// Gatekeeper's check of apps before they open.
    case gatekeeper(Bool)
    /// Wi-Fi's DNS servers; empty goes back to the router's.
    case wifiDNS([String])
    case firewallBlockAll(Bool)
    /// Enables and starts, or disables and stops, a sharing daemon.
    case sharingService(SharingService, Bool)
    case remoteAppleEvents(Bool)
    case printerSharing(Bool)
    case contentCaching(Bool)
    case power(PowerSetting, Bool)
    /// Forgets the account that logs in by itself, and the password stored for it.
    case disableAutoLogin
    /// Moves a file the user can't move into their Trash, handing it to them so emptying the
    /// Trash needs no password. Never overwrites what's already there.
    case moveToTrash(path: String, destination: String, user: Int)
    /// Moves a file back from the Trash and gives it its old owner.
    case putBack(path: String, destination: String, owner: Int, group: Int)
    /// Moves something the user can't move into Sammy's quarantine folder, handing it to them.
    /// Never overwrites what's already there.
    case quarantine(path: String, destination: String, user: Int)
    /// Deletes something Sammy moved to the Trash as root, for good. Only paths inside the
    /// Trash get here; `AppsModel.isInTrash` checks.
    case eraseFromTrash(path: String)
    /// Gives a network interface another hardware address, until the Mac restarts. macOS
    /// refuses while Wi-Fi is connected, so Wi-Fi is turned off and on first and the address
    /// set before it joins a network again. The step then reads the address back as root, since
    /// macOS hides it from apps: it fails when another address is in use, or, for a restore,
    /// when the one it `replaces` still is. Device and addresses are checked before they get here.
    case macAddress(device: String, address: String, isWiFi: Bool, replaces: String? = nil)
    /// Turns a daemon off (stops it, and launchd won't start it again) or back on, by its label
    /// and its plist in /Library/LaunchDaemons. Both are checked before they get here.
    case launchDaemon(label: String, plist: String, on: Bool)
    /// Removes a saved Wi-Fi network. Both are checked before they get here.
    case forgetWiFi(device: String, network: String)
    /// One of Maintenance's tasks that needs the administrator password.
    case maintenance(MaintenanceTask)

    /// One program run: its arguments, and whether failing is fine (stopping what isn't running).
    struct Invocation: Hashable {
        let arguments: [String]
        var mayFail = false
    }

    /// What runs, in order. Paths and values come from the catalog or are checked first.
    var invocations: [Invocation] {
        switch self {
        case .sharingService(let service, let on):
            let launchctl = Tool.launchctl.rawValue
            return on
                ? [Invocation(arguments: [launchctl, "enable", "system/\(service.label)"]),
                   Invocation(arguments: [launchctl, "bootstrap", "system", service.plist], mayFail: true)]
                : [Invocation(arguments: [launchctl, "disable", "system/\(service.label)"]),
                   Invocation(arguments: [launchctl, "bootout", "system/\(service.label)"], mayFail: true)]
        case .forgetWiFi(let device, let network):
            return [Invocation(arguments: [Tool.networksetup.rawValue, "-removepreferredwirelessnetwork", device, network])]
        case .launchDaemon(let label, let plist, let on):
            let launchctl = Tool.launchctl.rawValue
            return on
                ? [Invocation(arguments: [launchctl, "enable", "system/\(label)"]),
                   Invocation(arguments: [launchctl, "bootstrap", "system", plist], mayFail: true)]
                : [Invocation(arguments: [launchctl, "disable", "system/\(label)"]),
                   Invocation(arguments: [launchctl, "bootout", "system/\(label)"], mayFail: true)]
        case .disableAutoLogin:
            return [Invocation(arguments: ["/usr/bin/defaults", "delete", "/Library/Preferences/com.apple.loginwindow", "autoLoginUser"], mayFail: true),
                    Invocation(arguments: ["/bin/rm", "-f", "/etc/kcpassword"])]
        case .moveToTrash(let path, let destination, let user):
            return [Invocation(arguments: ["/bin/test", "!", "-e", destination]),
                    Invocation(arguments: ["/bin/mv", "-n", path, destination]),
                    Invocation(arguments: ["/usr/sbin/chown", "-R", String(user), destination], mayFail: true)]
        case .quarantine(let path, let destination, let user):
            return [Invocation(arguments: ["/bin/test", "!", "-e", destination]),
                    Invocation(arguments: ["/bin/mv", "-n", path, destination]),
                    Invocation(arguments: ["/usr/sbin/chown", "-R", String(user), destination], mayFail: true)]
        case .putBack(let path, let destination, let owner, let group):
            return [Invocation(arguments: ["/bin/test", "!", "-e", destination]),
                    Invocation(arguments: ["/bin/mv", "-n", path, destination]),
                    Invocation(arguments: ["/usr/sbin/chown", "-R", "\(owner):\(group)", destination], mayFail: true)]
        case .eraseFromTrash(let path):
            return [Invocation(arguments: ["/bin/rm", "-rf", "--", path])]
        case .macAddress(let device, let address, let isWiFi, let replaces):
            let set = Invocation(arguments: [Tool.ifconfig.rawValue, device, "ether", address])
            // What's in use now, read as root. macOS's stand-in for a hidden address proves
            // nothing, so it fails the check rather than passing as a change that stuck.
            let now = "a=$(\(Tool.ifconfig.rawValue) \(device) ether | /usr/bin/awk '/ether /{print $2}'); "
            let hidden = "[ \"$a\" != \"\(NetworkInterfaces.hiddenAddress)\" ]"
            let check = Invocation(arguments: ["/bin/sh", "-c", replaces.map { now + "[ \"$a\" != \"\($0)\" ] && " + hidden }
                ?? now + "[ \"$a\" = \"\(address)\" ]"])
            guard isWiFi else { return [set, check] }
            let networksetup = Tool.networksetup.rawValue
            return [Invocation(arguments: [networksetup, "-setairportpower", device, "off"]),
                    Invocation(arguments: ["/bin/sleep", "2"]),
                    Invocation(arguments: [networksetup, "-setairportpower", device, "on"]),
                    Invocation(arguments: ["/bin/sleep", "2"]),
                    set,
                    // Lets the network settings notice the new address.
                    Invocation(arguments: [networksetup, "-detectnewhardware"], mayFail: true),
                    // Long enough for Wi-Fi to join, when macOS may put its private address back.
                    Invocation(arguments: ["/bin/sleep", "3"]),
                    check]
        // Deleting what's already gone fails, and gone is what was asked for.
        case .systemDefault(_, _, nil), .startupMute(false):
            return arguments.map { Invocation(arguments: $0, mayFail: true) }
        default:
            return arguments.map { Invocation(arguments: $0) }
        }
    }

    /// The program and its arguments for each step.
    var arguments: [[String]] {
        switch self {
        case .sharingService, .disableAutoLogin, .moveToTrash, .quarantine, .putBack, .eraseFromTrash, .macAddress, .launchDaemon, .forgetWiFi:
            return invocations.map(\.arguments)
        case .maintenance(let task):
            return task.arguments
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
        case .hostName(let name):
            return [[Tool.scutil.rawValue, "--set", "HostName", name]]
        case .deleteApp(let app):
            return [["/bin/rm", "-rf"] + app.paths]
        case .gatekeeper(let on):
            return [[Tool.spctl.rawValue, on ? "--master-enable" : "--master-disable"]]
        case .wifiDNS(let servers):
            return [[Tool.networksetup.rawValue, "-setdnsservers", "Wi-Fi"] + (servers.isEmpty ? ["Empty"] : servers)]
        case .firewallBlockAll(let on):
            return [[Tool.socketfilterfw.rawValue, "--setblockall", on ? "on" : "off"]]
        case .remoteAppleEvents(let on):
            return [["/usr/sbin/systemsetup", "-f", "-setremoteappleevents", on ? "on" : "off"]]
        case .printerSharing(let on):
            return [[Tool.cupsctl.rawValue, on ? "--share-printers" : "--no-share-printers"]]
        case .contentCaching(let on):
            return [[Tool.assetCacheManager.rawValue, on ? "activate" : "deactivate"]]
        case .power(let setting, let on):
            return [[Tool.pmset.rawValue, "-a", setting.rawValue, on ? "1" : "0"]]
        }
    }

    /// A launchd label: letters, digits, dots, hyphens, and underscores, as plists use.
    static func isLaunchLabel(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 255 && !text.hasPrefix(".") && !text.hasPrefix("-")
            && text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) }
    }

    /// A bundle ID like "com.example.App": the same characters as a label.
    static func isBundleID(_ text: String) -> Bool { isLaunchLabel(text) }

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
            let line = commands.flatMap(\.invocations).map { step in
                let run = step.arguments.map(quoted).joined(separator: " ") + " >/dev/null 2>&1"
                // Grouped, so a step allowed to fail doesn't skip the ones after it.
                return step.mayFail ? "{ \(run) || true; }" : run
            }
            .joined(separator: " && ")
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
