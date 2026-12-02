import Foundation
import Security

/// Reads what the suspicious finder checks, the way KnockKnock does, and runs the fixed rules
/// in `SuspicionRules` over it. Nothing is sent anywhere, except that checking notarization
/// asks Apple about a program's code fingerprint when it carries no ticket, as Gatekeeper does.
nonisolated struct SuspiciousFinder: Sendable {
    let startup: StartupItemsReader
    let commands: any CommandRunning
    var hostsURL = URL(fileURLWithPath: "/etc/hosts")
    var signer: @Sendable (URL) -> CodeSigner = CodeSigner.read
    /// Whether Apple notarized the code, or nil when that can't be told.
    var notarization: @Sendable (URL) -> Bool? = Notarization.check
    var fileStart: @Sendable (String) -> Data = SuspiciousFinder.start(of:)
    var extensions = BrowserExtensionReader()
    /// Cron, shell files, extensions, certificates, DNS, and browser settings; nil in tests
    /// that don't give it a made-up Mac to read.
    var persistence: PersistenceReader?
    /// Sammy's own app, which never flags itself.
    var ownBundle = Bundle.main.bundleURL

    /// Startup items that break a rule; nil when macOS's list couldn't be read.
    @concurrent func startupFindings(now: Date = .now) async -> [SuspiciousFinding]? {
        guard let items = await startup.read() else { return nil }
        let own = VolumeWalker.realPath(ownBundle.path)
        return items.compactMap { item in
            let path = item.executablePath ?? (item.url?.pathExtension == "app" ? item.url?.path : nil)
            if let path, VolumeWalker.realPath(path) == own || VolumeWalker.realPath(path).hasPrefix(own + "/") { return nil }
            let program = path.map { signer(URL(fileURLWithPath: $0)) }
            let notarized = program?.isSigned == true && program?.isApple != true ? path.flatMap { notarization(URL(fileURLWithPath: $0)) } : nil
            let isScript = path.map { SuspicionRules.isScript(path: $0, start: fileStart($0)) } ?? false
            let parentTeam = item.parentURL.flatMap { signer($0).teamID }
            var rules = SuspicionRules.check(item, program: program, notarized: notarized, isScript: isScript, parentTeam: parentTeam, now: now)
            if let plist = item.url, plist.pathExtension == "plist", let job = NSDictionary(contentsOf: plist) {
                rules = SuspicionRules.launchJobRules(job, adding: rules)
            }
            guard !rules.isEmpty else { return nil }
            return SuspiciousFinding(
                id: "startup \(item.id)", name: item.displayName, source: .startupItem,
                detail: (path ?? item.url?.path)?.replacingOccurrences(of: NSHomeDirectory(), with: "~"),
                url: item.url ?? path.map(URL.init(fileURLWithPath:)), rules: rules,
                developer: item.developer ?? program?.developer,
                program: path.map(URL.init(fileURLWithPath:))
            )
        }
    }

    /// Device management, configuration profiles, proxies, and the hosts file.
    @concurrent func settingFindings(now: Date = .now) async -> [SuspiciousFinding] {
        async let status = commands.run(.profiles, ["status", "-type", "enrollment"])
        async let shown = commands.run(.profiles, ["show", "-type", "configuration"])
        async let proxy = commands.run(.scutil, ["--proxy"])
        var found: [SuspiciousFinding] = []
        if let status = await status, SuspicionRules.isManaged(fromStatus: status.text) {
            found.append(SuspiciousFinding(id: "managed", name: String(localized: "Device Management"), source: .setting,
                                           detail: String(localized: "Enrolled in MDM"), url: nil, rules: [.managed]))
        }
        for profile in SuspicionRules.profiles(fromShow: await shown?.text ?? "") {
            var rules: [SuspicionRule] = [.profile]
            if let installed = profile.installed, now.timeIntervalSince(installed) < 7 * 86_400 { rules.append(.recentlyAdded) }
            found.append(SuspiciousFinding(id: "profile \(profile.identifier)", name: profile.name.isEmpty ? profile.identifier : profile.name,
                                           source: .profile, detail: profile.organization ?? profile.identifier, url: nil, rules: rules))
        }
        let proxies = SuspicionRules.proxies(fromScutil: await proxy?.text ?? "")
        if !proxies.isEmpty {
            found.append(SuspiciousFinding(id: "proxy", name: String(localized: "Web Proxy"), source: .setting,
                                           detail: proxies.joined(separator: ", "), url: nil, rules: [.proxy]))
        }
        let hosts = SuspicionRules.hostsEntries((try? String(contentsOf: hostsURL, encoding: .utf8)) ?? "")
        if !hosts.isEmpty {
            found.append(SuspiciousFinding(id: "hosts", name: String(localized: "Hosts File"), source: .setting,
                                           detail: hosts.joined(separator: ", "), url: hostsURL, rules: [.hosts]))
        }
        return found
    }

    /// Apps that aren't signed or that Apple never notarized. Apple's own, and Sammy, are left out.
    @concurrent func appFindings(roots: [URL] = AppScanner.defaultRoots) async -> [SuspiciousFinding] {
        let ownID = Bundle.main.bundleIdentifier.map { $0.replacingOccurrences(of: ".dev", with: "") }
        return AppScanner.scan(roots).filter { app in
            !app.isApple && (ownID == nil || app.bundleID.map { $0.replacingOccurrences(of: ".dev", with: "") } != ownID)
        }.compactMap { app in
            let program = signer(app.url)
            var rules: [SuspicionRule] = []
            if program.isAdHoc {
                rules.append(.adHoc)
            } else if !program.isSigned {
                rules.append(.notSigned)
            } else if !program.isApple, notarization(app.url) == false {
                rules.append(.notNotarized)
            }
            if SuspicionRules.isHiddenOrTemporary(app.url.path) { rules.append(.hiddenPlace) }
            guard !rules.isEmpty else { return nil }
            return SuspiciousFinding(id: "app \(app.url.path)", name: app.name, source: .app,
                                     detail: app.url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"),
                                     url: app.url, rules: rules, developer: program.developer, program: app.url)
        }
    }

    /// Browser extensions that didn't come through their browser's store, or came in the last week.
    @concurrent func extensionFindings(now: Date = .now) async -> [SuspiciousFinding] {
        extensions.read().compactMap { item in
            var rules: [SuspicionRule] = []
            if !item.isFromStore { rules.append(.outsideStore) }
            if let installed = item.installed, now.timeIntervalSince(installed) < 7 * 86_400 { rules.append(.recentlyAdded) }
            guard !rules.isEmpty else { return nil }
            return SuspiciousFinding(id: "extension \(item.browser) \(item.id)", name: item.name, source: .browserExtension,
                                     detail: item.browser, url: item.folder, rules: rules)
        }
    }

    /// Cron and at jobs, login hooks, shell files, extensions, certificates, DNS, and browsers.
    @concurrent func persistenceFindings() async -> [SuspiciousFinding] {
        await persistence?.findings() ?? []
    }

    /// The first two bytes, enough to see "#!".
    static func start(of path: String) -> Data {
        guard let handle = FileHandle(forReadingAtPath: path) else { return Data() }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 2)) ?? Data()
    }
}

nonisolated enum Notarization {
    /// True for code Apple notarized, and for Apple's own and the App Store's (Mac, iPhone, and iPad apps), which Apple
    /// checks another way; false for other signed code; nil when it can't be read. Only the
    /// signature is checked, not every file, so it's quick.
    static func check(_ url: URL) -> Bool? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var requirement: SecRequirement?
        // The App Store signs Mac apps with its own certificate, and iPhone and iPad apps as
        // "Apple iPhone OS Application Signing".
        let text = "anchor apple or (anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists)"
            + " or (anchor apple generic and certificate leaf[subject.CN] = \"Apple iPhone OS Application Signing\") or notarized"
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else { return nil }
        let flags = SecCSFlags(rawValue: UInt32(kSecCSDoNotValidateExecutable) | UInt32(kSecCSDoNotValidateResources))
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
}
