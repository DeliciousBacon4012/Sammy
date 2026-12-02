import Foundation

/// The places outside Login Items where something can start itself or change how the Mac
/// trusts and finds things: cron and at jobs, login hooks, shell startup files, sign-in
/// plug-ins, system and kernel extensions, trusted certificates, DNS, and browser policies
/// and search engines. It only reads.
nonisolated struct PersistenceReader: Sendable {
    var home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    /// "/" on a Mac; a made-up folder in tests.
    var root = URL(fileURLWithPath: "/", isDirectory: true)
    var commands: any CommandRunning
    var signer: @Sendable (URL) -> CodeSigner = CodeSigner.read
    /// Browser profiles live under here.
    var support = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")

    static let shellFiles = [".zshrc", ".zprofile", ".zshenv", ".zlogin", ".zlogout", ".bashrc", ".bash_profile", ".bash_login", ".profile"]
    static let systemShellFiles = ["etc/zshrc", "etc/zprofile", "etc/zshenv", "etc/zlogin", "etc/profile", "etc/bashrc"]
    /// Chromium browsers' preference domains, for their policies.
    static let chromiumDomains = [
        ("com.google.Chrome", "Chrome"), ("com.google.Chrome.beta", "Chrome Beta"), ("org.chromium.Chromium", "Chromium"),
        ("com.brave.Browser", "Brave"), ("com.microsoft.Edge", "Edge"), ("company.thebrowser.Browser", "Arc"),
        ("com.vivaldi.Vivaldi", "Vivaldi"), ("com.operasoftware.Opera", "Opera"),
    ]

    func findings() async -> [SuspiciousFinding] {
        async let scheduled = scheduledFindings()
        async let addOns = addOnFindings()
        async let settings = settingFindings()
        return await scheduled + addOns + settings + browserFindings()
    }

    // MARK: Scheduled and shell

    /// Cron and at jobs, login hooks, and shell startup lines that run downloads or inject code.
    func scheduledFindings() async -> [SuspiciousFinding] {
        async let userCron = commands.run(.crontab, ["-l"])
        async let queued = commands.run(.atq, [])
        var found: [SuspiciousFinding] = []
        var jobs: [(String, String)] = []
        if let userCron = await userCron, userCron.status == 0 {
            jobs += PersistenceRules.cronJobs(userCron.text).map { ($0, String(localized: "Your crontab")) }
        }
        if let system = try? String(contentsOf: root.appendingPathComponent("etc/crontab"), encoding: .utf8) {
            jobs += PersistenceRules.cronJobs(system).map { ($0, "/etc/crontab") }
        }
        for (index, (job, place)) in jobs.enumerated() {
            found.append(SuspiciousFinding(id: "cron \(index) \(job)", name: String(localized: "Cron Job"), source: .scheduled,
                                           detail: job, url: nil, rules: Self.rules(forCommand: job, base: [.scheduled]),
                                           developer: place))
        }
        if let queued = await queued, queued.status == 0 {
            for job in PersistenceRules.atJobs(queued.text) {
                found.append(SuspiciousFinding(id: "at \(job)", name: String(localized: "At Job"), source: .scheduled,
                                               detail: job, url: nil, rules: [.scheduled]))
            }
        }
        for plist in [root.appendingPathComponent("Library/Preferences/com.apple.loginwindow.plist"),
                      home.appendingPathComponent("Library/Preferences/com.apple.loginwindow.plist")] {
            guard let values = NSDictionary(contentsOf: plist) else { continue }
            for key in ["LoginHook", "LogoutHook"] {
                guard let script = values[key] as? String, !script.isEmpty else { continue }
                found.append(SuspiciousFinding(id: "\(key) \(plist.path)", name: key == "LoginHook" ? String(localized: "Login Hook") : String(localized: "Logout Hook"),
                                               source: .scheduled, detail: script, url: URL(fileURLWithPath: script),
                                               rules: Self.rules(forCommand: script, base: [.loginHook]), program: URL(fileURLWithPath: script)))
            }
        }
        let files = Self.shellFiles.map { home.appendingPathComponent($0) } + Self.systemShellFiles.map { root.appendingPathComponent($0) }
        for file in files {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for (number, line, rules) in PersistenceRules.shellLines(text) {
                let shown = line.count > 160 ? line.prefix(160) + "…" : Substring(line)
                found.append(SuspiciousFinding(id: "shell \(file.path):\(number)", name: file.lastPathComponent, source: .scheduled,
                                               detail: String(localized: "Line \(number): \(String(shown))"), url: file, rules: rules))
            }
        }
        return found
    }

    /// The rules a command line breaks, beyond `base`.
    static func rules(forCommand command: String, base: [SuspicionRule]) -> [SuspicionRule] {
        var rules = base
        if PersistenceRules.runsDownload(command) { rules.insert(.runsDownload, at: 0) }
        if PersistenceRules.injectsCode(command) { rules.insert(.injectsCode, at: 0) }
        if command.split(separator: " ").contains(where: { SuspicionRules.isHiddenOrTemporary(String($0)) }) { rules.append(.hiddenPlace) }
        return rules
    }

    // MARK: Sign-in plug-ins and extensions

    /// Sign-in plug-ins, system extensions, and kernel extensions that aren't Apple's.
    func addOnFindings() async -> [SuspiciousFinding] {
        async let listed = commands.run(.systemextensionsctl, ["list"])
        var found: [SuspiciousFinding] = []
        let files = FileManager.default
        let plugins = root.appendingPathComponent("Library/Security/SecurityAgentPlugins")
        for bundle in (try? files.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)) ?? [] where bundle.pathExtension == "bundle" {
            let signed = signer(bundle)
            guard !signed.isApple else { continue }
            found.append(SuspiciousFinding(id: "authPlugin \(bundle.path)", name: bundle.deletingPathExtension().lastPathComponent,
                                           source: .systemAddOn, detail: bundle.path, url: bundle,
                                           rules: Self.signingRules(signed) + [.authPlugin], developer: signed.developer, program: bundle))
        }
        let kexts = root.appendingPathComponent("Library/Extensions")
        for kext in (try? files.contentsOfDirectory(at: kexts, includingPropertiesForKeys: nil)) ?? [] where kext.pathExtension == "kext" {
            let signed = signer(kext)
            guard !signed.isApple else { continue }
            found.append(SuspiciousFinding(id: "kext \(kext.path)", name: kext.deletingPathExtension().lastPathComponent,
                                           source: .systemAddOn, detail: String(localized: "Kernel extension"), url: kext,
                                           rules: Self.signingRules(signed) + [.systemExtension], developer: signed.developer))
        }
        if let listed = await listed, listed.status == 0 {
            for item in PersistenceRules.systemExtensions(listed.text) {
                found.append(SuspiciousFinding(id: "sysext \(item.bundleID)", name: item.name, source: .systemAddOn,
                                               detail: [item.kind.isEmpty ? nil : String(localized: "\(item.kind) extension"), item.state].compactMap(\.self).joined(separator: " · "),
                                               url: nil, rules: [.systemExtension], developer: item.teamID.map { String(localized: "Team \($0)") }))
            }
        }
        return found
    }

    static func signingRules(_ signer: CodeSigner) -> [SuspicionRule] {
        signer.isAdHoc ? [.adHoc] : signer.isSigned ? [] : [.notSigned]
    }

    // MARK: Certificates and DNS

    /// Certificates trusted by hand, DNS servers set by hand, and per-domain resolvers.
    func settingFindings() async -> [SuspiciousFinding] {
        async let mine = commands.run(.security, ["dump-trust-settings"])
        async let everyone = commands.run(.security, ["dump-trust-settings", "-d"])
        var found: [SuspiciousFinding] = []
        for (output, scope) in [(await mine, String(localized: "Trusted for you")), (await everyone, String(localized: "Trusted for everyone on this Mac"))] {
            guard let output, output.status == 0 else { continue }
            for name in PersistenceRules.trustedCertificates(output.text) {
                found.append(SuspiciousFinding(id: "certificate \(scope) \(name)", name: name, source: .setting,
                                               detail: scope, url: nil, rules: [.trustedCertificate]))
            }
        }
        let preferences = root.appendingPathComponent("Library/Preferences/SystemConfiguration/preferences.plist")
        if let values = NSDictionary(contentsOf: preferences) as? [String: Any] {
            for (service, servers) in PersistenceRules.dnsServers(fromPreferences: values) {
                found.append(SuspiciousFinding(id: "dns \(service)", name: String(localized: "DNS for \(service)"), source: .setting,
                                               detail: Self.describe(servers), url: nil, rules: [.dnsChanged]))
            }
        }
        let resolvers = root.appendingPathComponent("etc/resolver")
        for file in (try? FileManager.default.contentsOfDirectory(at: resolvers, includingPropertiesForKeys: nil)) ?? [] {
            let servers = PersistenceRules.resolverServers((try? String(contentsOf: file, encoding: .utf8)) ?? "")
            guard !servers.isEmpty else { continue }
            found.append(SuspiciousFinding(id: "resolver \(file.lastPathComponent)", name: String(localized: "DNS for \(file.lastPathComponent)"),
                                           source: .setting, detail: Self.describe(servers), url: file, rules: [.dnsChanged]))
        }
        return found
    }

    /// "1.1.1.1 (Cloudflare), 10.0.0.53".
    static func describe(_ servers: [String]) -> String {
        servers.map { server in PersistenceRules.dnsProvider(server).map { "\(server) (\($0))" } ?? server }.joined(separator: ", ")
    }

    // MARK: Browsers

    /// Chromium policies that force extensions, pages, search, or a proxy; Firefox's
    /// policies.json; and Chromium profiles whose search or start page was hijacked.
    func browserFindings() -> [SuspiciousFinding] {
        var found: [SuspiciousFinding] = []
        let managed = root.appendingPathComponent("Library/Managed Preferences")
        let user = home.lastPathComponent
        for (domain, browser) in Self.chromiumDomains {
            let places = [managed.appendingPathComponent("\(domain).plist"), managed.appendingPathComponent("\(user)/\(domain).plist"),
                          root.appendingPathComponent("Library/Preferences/\(domain).plist"), home.appendingPathComponent("Library/Preferences/\(domain).plist")]
            var said: [String] = []
            var source: URL?
            for place in places {
                guard let policy = NSDictionary(contentsOf: place) as? [String: Any] else { continue }
                let summary = PersistenceRules.policySummary(policy)
                if !summary.isEmpty, source == nil { source = place }
                said += summary.filter { !said.contains($0) }
            }
            guard let source, !said.isEmpty else { continue }
            found.append(SuspiciousFinding(id: "policy \(domain)", name: String(localized: "\(browser) Policy"), source: .browserSetting,
                                           detail: said.joined(separator: ", "), url: source, rules: [.browserPolicy]))
        }
        for firefox in ["Applications/Firefox.app/Contents/Resources/distribution/policies.json", "Library/Application Support/Mozilla/policies.json"] {
            let file = root.appendingPathComponent(firefox)
            guard let data = try? Data(contentsOf: file),
                  let policies = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["policies"] as? [String: Any],
                  !policies.isEmpty else { continue }
            found.append(SuspiciousFinding(id: "policy firefox \(firefox)", name: String(localized: "Firefox Policy"), source: .browserSetting,
                                           detail: policies.keys.sorted().joined(separator: ", "), url: file, rules: [.browserPolicy]))
        }
        for (folder, browser) in BrowserExtensionReader.chromiumFamily {
            let profiles = (try? FileManager.default.contentsOfDirectory(at: support.appendingPathComponent(folder), includingPropertiesForKeys: nil)) ?? []
            for profile in profiles {
                guard let data = try? Data(contentsOf: profile.appendingPathComponent("Preferences")) else { continue }
                let start = PersistenceRules.chromiumStart(data)
                var said: [String] = []
                if let search = start.search, PersistenceRules.isUnusualSearch(search) {
                    said.append(String(localized: "searches with \(PersistenceRules.host(of: search) ?? search)"))
                }
                for page in start.startPages where PersistenceRules.isSearchLikeStartPage(page) {
                    said.append(String(localized: "opens \(PersistenceRules.host(of: page) ?? page) at start"))
                }
                guard !said.isEmpty else { continue }
                let name = profile.lastPathComponent == "Default" ? browser : "\(browser) (\(profile.lastPathComponent))"
                found.append(SuspiciousFinding(id: "search \(profile.path)", name: name, source: .browserSetting,
                                               detail: said.joined(separator: ", "), url: nil, rules: [.searchChanged]))
            }
        }
        return found
    }
}
