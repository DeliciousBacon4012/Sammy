import Foundation

/// A fixed rule the suspicious finder checks. Each finding names the rules it broke, so the
/// reason is always one of these and never a guess.
nonisolated enum SuspicionRule: String, CaseIterable, Comparable, Hashable, Sendable {
    case deletedProgram
    case notSigned
    case adHoc
    case signerMismatch
    case injectsCode
    case runsDownload
    case hiddenPlace
    case loginHook
    case trustedCertificate
    case browserPolicy
    case managed
    case profile
    case proxy
    case hosts
    case notNotarized
    case script
    case scheduled
    case authPlugin
    case systemExtension
    case dnsChanged
    case searchChanged
    case outsideStore
    case recentlyAdded

    /// Most serious first.
    static func < (lhs: Self, rhs: Self) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }

    var title: String {
        switch self {
        case .deletedProgram: String(localized: "Program deleted while running")
        case .notSigned: String(localized: "Not signed")
        case .adHoc: String(localized: "Signed ad hoc")
        case .signerMismatch: String(localized: "Signed by someone else")
        case .injectsCode: String(localized: "Loads code into other programs")
        case .runsDownload: String(localized: "Runs something it downloads")
        case .loginHook: String(localized: "Login hook")
        case .trustedCertificate: String(localized: "Trusted certificate added")
        case .browserPolicy: String(localized: "Browser settings forced")
        case .scheduled: String(localized: "Runs on a schedule")
        case .authPlugin: String(localized: "Sign-in plug-in")
        case .systemExtension: String(localized: "System extension")
        case .dnsChanged: String(localized: "DNS set by hand")
        case .searchChanged: String(localized: "Unusual search engine")
        case .hiddenPlace: String(localized: "Runs from a hidden or temporary folder")
        case .managed: String(localized: "Managed by an organization")
        case .profile: String(localized: "Configuration profile")
        case .proxy: String(localized: "Proxy turned on")
        case .hosts: String(localized: "Hosts file changed")
        case .notNotarized: String(localized: "Not notarized")
        case .script: String(localized: "Script that starts on its own")
        case .outsideStore: String(localized: "Not from its browser's store")
        case .recentlyAdded: String(localized: "Added in the last week")
        }
    }

    /// Why the rule matters, in plain words.
    var detail: String {
        switch self {
        case .deletedProgram: String(localized: "Its program file is gone, though it still runs. Malware sometimes deletes itself to hide; an app that just updated does too until it restarts.")
        case .notSigned: String(localized: "No developer vouches for it, so nothing says who made it or that it wasn't changed.")
        case .adHoc: String(localized: "Its signature names no developer, so anyone could have made it. Apps built on this Mac are signed this way too.")
        case .signerMismatch: String(localized: "It belongs to an app but was signed by a different developer than the app.")
        case .injectsCode: String(localized: "DYLD_INSERT_LIBRARIES makes programs load a library they didn't ask for, a way to spy on or change them.")
        case .runsDownload: String(localized: "It fetches something from the internet and runs it at once, so what runs can change at any time.")
        case .loginHook: String(localized: "An old way to run a script as the administrator at every login. Apple retired it years ago, so few apps still use it.")
        case .trustedCertificate: String(localized: "macOS was told to trust this certificate for secure sites. Whoever holds its key can read and change secure web traffic.")
        case .browserPolicy: String(localized: "A policy installs extensions or locks the homepage, search, or proxy. Adware does this so you can't change them back.")
        case .scheduled: String(localized: "A cron or at job runs a command on a schedule, out of sight of Login Items.")
        case .authPlugin: String(localized: "It runs inside the macOS sign-in window and can see the passwords typed there.")
        case .systemExtension: String(localized: "It works below every app: filtering network traffic, watching files, or driving a device.")
        case .dnsChanged: String(localized: "Every website's name is looked up through these servers, which could send you somewhere else.")
        case .searchChanged: String(localized: "Searches from the address bar go to a site that isn't a common search engine, which is how search hijackers make money.")
        case .hiddenPlace: String(localized: "Programs that hide in dot folders or temporary folders are a common sign of malware.")
        case .managed: String(localized: "An organization can install apps, change settings, and see information on this Mac.")
        case .profile: String(localized: "Profiles can change settings, route traffic, and trust certificates. Keep only ones you installed.")
        case .proxy: String(localized: "Web traffic goes through another computer, which can see or change it.")
        case .hosts: String(localized: "Names in /etc/hosts go to the addresses listed there instead of where they really are.")
        case .notNotarized: String(localized: "Apple never checked this developer's code for malware.")
        case .script: String(localized: "A script starts with the Mac or at login. Scripts are easy to write and easy to hide in.")
        case .outsideStore: String(localized: "It was added from a file or by another app, not from the browser's extension store.")
        case .recentlyAdded: String(localized: "New things that start on their own are worth a look if you don't remember adding them.")
        }
    }

    /// Worth looking at now, rather than only worth knowing.
    var isSerious: Bool {
        switch self {
        case .deletedProgram, .notSigned, .adHoc, .signerMismatch, .injectsCode, .runsDownload, .hiddenPlace, .loginHook, .trustedCertificate,
             .browserPolicy, .managed, .proxy, .hosts: true
        default: false
        }
    }
}

/// Something that broke at least one rule.
nonisolated struct SuspiciousFinding: Identifiable, Hashable, Sendable {
    nonisolated enum Source: String, CaseIterable, Hashable, Sendable {
        case startupItem, scheduled, app, systemAddOn, browserExtension, browserSetting, profile, setting
    }

    let id: String
    let name: String
    let source: Source
    /// A path, a value, or who made it, shown under the name.
    let detail: String?
    let url: URL?
    let rules: [SuspicionRule]
    /// Who signed it, when anyone did.
    var developer: String?
    /// The program or app it runs, for VirusTotal.
    var program: URL?

    var isSerious: Bool { rules.contains(where: \.isSerious) }
}

/// The rules themselves, as plain functions over what was read.
nonisolated enum SuspicionRules {
    /// Programs that read a script and run it; a startup item whose program is one of these is a script.
    static let interpreters: Set<String> = [
        "/bin/sh", "/bin/bash", "/bin/zsh", "/bin/csh", "/bin/tcsh", "/bin/ksh", "/bin/dash",
        "/usr/bin/env", "/usr/bin/python3", "/usr/bin/perl", "/usr/bin/ruby", "/usr/bin/osascript",
    ]

    /// A folder whose name starts with a dot, or a temporary or shared folder.
    static func isHiddenOrTemporary(_ path: String) -> Bool {
        let places = ["/tmp/", "/private/tmp/", "/var/tmp/", "/private/var/tmp/", "/var/folders/", "/private/var/folders/", "/Users/Shared/"]
        if places.contains(where: path.hasPrefix) { return true }
        return path.split(separator: "/").dropLast().contains { $0.hasPrefix(".") && $0 != "." && $0 != ".." }
    }

    /// An interpreter, or a file that starts with "#!".
    static func isScript(path: String, start: Data) -> Bool {
        interpreters.contains(path) || start.starts(with: Data("#!".utf8))
    }

    /// The rules a startup item breaks. `program` is what its program's signature says,
    /// `notarized` whether Apple notarized it (nil when that can't be told), and `parentTeam`
    /// the team that signed the app it comes with.
    static func check(_ item: StartupItem, program: CodeSigner?, notarized: Bool?, isScript: Bool, parentTeam: String?, now: Date) -> [SuspicionRule] {
        guard !item.isApple, program?.isApple != true else { return [] }
        var rules: [SuspicionRule] = []
        let teamID = item.teamID ?? program?.teamID
        if program?.isAdHoc == true { rules.append(.adHoc) } else if !item.isSigned, program?.isSigned != true { rules.append(.notSigned) }
        if let teamID, let parentTeam, teamID != parentTeam { rules.append(.signerMismatch) }
        if let path = item.executablePath ?? item.url?.path, isHiddenOrTemporary(path) { rules.append(.hiddenPlace) }
        if notarized == false, !rules.contains(.notSigned) { rules.append(.notNotarized) }
        if isScript { rules.append(.script) }
        if let appeared = item.appeared, now.timeIntervalSince(appeared) < 7 * 86_400 { rules.append(.recentlyAdded) }
        return rules
    }

    /// Adds what a launch agent's or daemon's own plist says: libraries it forces into the
    /// program, and a command that runs a download. Apple's own jobs aren't checked.
    static func launchJobRules(_ job: NSDictionary, adding rules: [SuspicionRule]) -> [SuspicionRule] {
        guard let label = job["Label"] as? String, !label.hasPrefix("com.apple.") else { return rules }
        var rules = rules
        let environment = job["EnvironmentVariables"] as? [String: Any] ?? [:]
        if environment.keys.contains("DYLD_INSERT_LIBRARIES"), !rules.contains(.injectsCode) { rules.insert(.injectsCode, at: 0) }
        let command = ((job["ProgramArguments"] as? [String]) ?? []).joined(separator: " ")
        if PersistenceRules.runsDownload(command), !rules.contains(.runsDownload) { rules.insert(.runsDownload, at: 0) }
        return rules
    }

    /// Lines in /etc/hosts beyond the ones macOS comes with.
    static func hostsEntries(_ text: String) -> [String] {
        let standard: Set<String> = ["127.0.0.1 localhost", "255.255.255.255 broadcasthost", "::1 localhost", "fe80::1%lo0 localhost"]
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let content = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let words = content.split(whereSeparator: \.isWhitespace)
            guard words.count >= 2 else { return nil }
            let entry = words.joined(separator: " ")
            return standard.contains(entry) ? nil : entry
        }
    }

    /// The proxies `scutil --proxy` says are on: "HTTP proxy.example.com:8080", "Automatic (PAC)".
    static func proxies(fromScutil text: String) -> [String] {
        var values: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { values[parts[0]] = parts[1] }
        }
        var found: [String] = []
        for (key, title) in [("HTTP", "HTTP"), ("HTTPS", "HTTPS"), ("SOCKS", "SOCKS"), ("FTP", "FTP"), ("RTSP", "RTSP"), ("Gopher", "Gopher")]
        where values["\(key)Enable"] == "1" {
            let host = values["\(key)Proxy"].map { host in values["\(key)Port"].map { "\(host):\($0)" } ?? host }
            found.append([title, host].compactMap(\.self).joined(separator: " "))
        }
        if values["ProxyAutoConfigEnable"] == "1" {
            found.append(["Automatic", values["ProxyAutoConfigURLString"]].compactMap(\.self).joined(separator: " "))
        }
        if values["ProxyAutoDiscoveryEnable"] == "1" { found.append("Auto Discovery") }
        return found
    }

    /// A configuration profile as `profiles show -type configuration` lists it.
    nonisolated struct Profile: Hashable, Sendable {
        var name: String
        var identifier: String
        var organization: String?
        var installed: Date?
    }

    /// Screen Time keeps its limits in a profile of Apple's own, which isn't a finding, and neither is Sammy's Encrypted DNS.
    static func profiles(fromShow text: String) -> [Profile] {
        var profiles: [Profile] = []
        var current: Profile?
        func finish() {
            if let current, !current.identifier.hasPrefix("com.apple.ManagedSettings."), current.identifier != EncryptedDNS.profileIdentifier { profiles.append(current) }
            current = nil
        }
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withFullDate, .withSpaceBetweenDateAndTime, .withTime, .withColonSeparatorInTime]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let range = line.range(of: "attribute: ") else { continue }
            let pair = line[range.upperBound...].split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2 else { continue }
            let value = pair[1] == "(null)" ? nil : pair[1]
            switch pair[0] {
            case "name":
                finish()
                current = Profile(name: value ?? "", identifier: "")
            case "organization": current?.organization = value
            case "installationDate": current?.installed = value.flatMap { dates.date(from: String($0.prefix(19))) }
            case "profileIdentifier": current?.identifier = value ?? ""
            default: break
            }
        }
        finish()
        return profiles
    }

    /// Whether `profiles status -type enrollment` says the Mac is enrolled in device management.
    static func isManaged(fromStatus text: String) -> Bool {
        text.split(whereSeparator: \.isNewline).contains { line in
            let lower = line.lowercased()
            return (lower.hasPrefix("mdm enrollment:") || lower.hasPrefix("enrolled via dep:")) && lower.contains("yes")
        }
    }
}
