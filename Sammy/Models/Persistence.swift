import Foundation

/// Plain functions over what the persistence reader finds: crontabs, shell startup files,
/// `systemextensionsctl`, trust settings, network preferences, and browser settings.
nonisolated enum PersistenceRules {
    /// A line that fetches something from the internet and runs it: `curl … | sh`,
    /// `bash -c "$(curl …)"`, `source <(curl …)`, or base64 decoded straight into a shell.
    static func runsDownload(_ line: String) -> Bool {
        let patterns = [
            #"\b(curl|wget)\b[^|]*\|\s*(sudo\s+)?(\S*/)?(env\s+)?(sh|bash|zsh|dash|ksh|python3?|perl|ruby|osascript)\b"#,
            #"\b(eval|source|sh\s+-c|bash\s+-c|zsh\s+-c)\s+["']?\$\(\s*(curl|wget)\b"#,
            #"<\(\s*(curl|wget)\b"#,
            #"\bbase64\s+(-d|-D|--decode)\b[^|]*\|\s*(sh|bash|zsh)\b"#,
        ]
        return patterns.contains { line.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// A line that makes programs load a library they didn't ask for.
    static func injectsCode(_ line: String) -> Bool {
        line.range(of: #"\bDYLD_INSERT_LIBRARIES\s*="#, options: .regularExpression) != nil
    }

    /// Lines worth a look in a shell startup file, with their line numbers.
    static func shellLines(_ text: String) -> [(number: Int, line: String, rules: [SuspicionRule])] {
        text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().compactMap { index, raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            var rules: [SuspicionRule] = []
            if injectsCode(line) { rules.append(.injectsCode) }
            if runsDownload(line) { rules.append(.runsDownload) }
            return rules.isEmpty ? nil : (index + 1, line, rules)
        }
    }

    /// Jobs in a crontab: lines that aren't blank, comments, or variable settings.
    static func cronJobs(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("crontab:"),
                  line.range(of: #"^[A-Za-z_][A-Za-z0-9_]*\s*="#, options: .regularExpression) == nil else { return nil }
            return line
        }
    }

    /// Jobs `atq` lists, like "3	Tue Dec  2 10:00:00 2026 a har".
    static func atJobs(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let first = line.split(whereSeparator: \.isWhitespace).first, Int(first) != nil else { return nil }
            return line.trimmingCharacters(in: .whitespaces)
        }
    }

    nonisolated struct SystemExtension: Hashable, Sendable {
        var teamID: String?
        var bundleID: String
        var name: String
        var state: String
        /// "Network", "Driver", "Endpoint Security", and so on.
        var kind: String
    }

    /// What `systemextensionsctl list` lists.
    static func systemExtensions(_ text: String) -> [SystemExtension] {
        var kind = ""
        var found: [SystemExtension] = []
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("---") {
                let category = line.dropFirst(3).trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? ""
                let short = category.split(separator: ".").last.map(String.init) ?? ""
                kind = short.replacingOccurrences(of: "_extension", with: "").split(separator: "_")
                    .map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
                continue
            }
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            // The header row names the columns.
            guard fields.count >= 6, fields[2] != "teamID", let open = fields[3].range(of: " (") else { continue }
            let state = fields[5].trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            found.append(SystemExtension(teamID: fields[2] == "-" || fields[2].isEmpty ? nil : fields[2],
                                         bundleID: String(fields[3][..<open.lowerBound]), name: fields[4], state: state, kind: kind))
        }
        return found
    }

    /// Certificates `security dump-trust-settings` says are trusted as roots: settings that
    /// say so, or none at all, which means always trust.
    static func trustedCertificates(_ text: String) -> [String] {
        var trusted: [String] = []
        var current: String?
        var isTrusted = false
        func finish() {
            if let current, isTrusted { trusted.append(current) }
        }
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Cert "), let colon = line.firstIndex(of: ":") {
                finish()
                current = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                isTrusted = false
            } else if line.hasPrefix("Number of trust settings"), line.hasSuffix(": 0") {
                isTrusted = true
            } else if line.hasPrefix("Result Type"), line.contains("TrustRoot") || line.contains("TrustAsRoot") {
                isTrusted = true
            }
        }
        finish()
        return trusted
    }

    /// DNS servers set by hand on each network service, from SystemConfiguration's preferences.
    static func dnsServers(fromPreferences preferences: [String: Any]) -> [(service: String, servers: [String])] {
        let services = preferences["NetworkServices"] as? [String: Any] ?? [:]
        return services.values.compactMap { value in
            guard let service = value as? [String: Any],
                  let servers = (service["DNS"] as? [String: Any])?["ServerAddresses"] as? [String], !servers.isEmpty else { return nil }
            return (service["UserDefinedName"] as? String ?? "Network", servers)
        }
        .sorted { $0.service < $1.service }
    }

    /// The `nameserver` lines of a file in /etc/resolver.
    static func resolverServers(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let words = line.split(whereSeparator: \.isWhitespace)
            return words.count >= 2 && words[0] == "nameserver" ? String(words[1]) : nil
        }
    }

    /// Who runs a well-known public DNS server.
    static func dnsProvider(_ server: String) -> String? {
        let providers: [String: String] = [
            "1.1.1.1": "Cloudflare", "1.0.0.1": "Cloudflare", "2606:4700:4700::1111": "Cloudflare", "2606:4700:4700::1001": "Cloudflare",
            "8.8.8.8": "Google", "8.8.4.4": "Google", "2001:4860:4860::8888": "Google", "2001:4860:4860::8844": "Google",
            "9.9.9.9": "Quad9", "149.112.112.112": "Quad9", "208.67.222.222": "OpenDNS", "208.67.220.220": "OpenDNS",
            "194.242.2.2": "Mullvad", "94.140.14.14": "AdGuard", "94.140.15.15": "AdGuard",
        ]
        return providers[server]
    }

    /// What a Chromium policy file changes, in plain words. Empty when it changes nothing
    /// adware would.
    static func policySummary(_ policy: [String: Any]) -> [String] {
        var said: [String] = []
        if let forced = policy["ExtensionInstallForcelist"] as? [Any], !forced.isEmpty {
            said.append(forced.count == 1 ? String(localized: "installs 1 extension") : String(localized: "installs \(forced.count) extensions"))
        }
        if policy["ExtensionSettings"] != nil { said.append(String(localized: "controls extensions")) }
        if policy["ExtensionInstallSources"] != nil { said.append(String(localized: "allows extensions from other sites")) }
        if let search = policy["DefaultSearchProviderSearchURL"] as? String {
            said.append(String(localized: "searches with \(host(of: search) ?? search)"))
        }
        if let home = policy["HomepageLocation"] as? String { said.append(String(localized: "opens \(host(of: home) ?? home) as the homepage")) }
        if let page = policy["NewTabPageLocation"] as? String { said.append(String(localized: "opens \(host(of: page) ?? page) in new tabs")) }
        if let pages = policy["RestoreOnStartupURLs"] as? [String], !pages.isEmpty {
            said.append(String(localized: "opens \(pages.compactMap { host(of: $0) }.formatted(.list(type: .and))) at start"))
        }
        if ["ProxySettings", "ProxyServer", "ProxyPacUrl", "ProxyMode"].contains(where: { policy[$0] != nil }) {
            said.append(String(localized: "sets a proxy"))
        }
        return said
    }

    /// Search engines most people use. Yahoo is common, but its "yhs" partner searches are how
    /// most search hijackers earn money, so those don't count.
    static let knownSearchHosts = [
        "google.", "bing.com", "duckduckgo.com", "yahoo.", "ecosia.org", "search.brave.com", "startpage.com",
        "kagi.com", "perplexity.ai", "qwant.com", "yandex.", "baidu.com", "naver.com", "you.com", "mojeek.com",
        "chatgpt.com", "seznam.cz", "sogou.com", "so.com", "daum.net", "ask.com",
    ]

    /// A search address that isn't a common search engine, or a Yahoo partner search.
    static func isUnusualSearch(_ address: String) -> Bool {
        guard let host = host(of: address) else { return false }
        if address.contains("/yhs/") || address.contains("hspart=") { return true }
        return !knownSearchHosts.contains { known in
            known.hasSuffix(".") ? host.hasPrefix(known) || host.contains("." + known) : host == known || host.hasSuffix("." + known)
        }
    }

    /// A start page that's really a search page on a site that isn't a common search engine.
    static func isSearchLikeStartPage(_ address: String) -> Bool {
        address.lowercased().contains("search") && isUnusualSearch(address)
    }

    /// The search address and start pages a Chromium profile's Preferences set by hand.
    static func chromiumStart(_ data: Data) -> (search: String?, startPages: [String]) {
        guard let preferences = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return (nil, []) }
        let template = (preferences["default_search_provider_data"] as? [String: Any])?["template_url_data"] as? [String: Any]
        var pages: [String] = []
        if let session = preferences["session"] as? [String: Any], session["restore_on_startup"] as? Int == 4 {
            pages += session["startup_urls"] as? [String] ?? []
        }
        if preferences["homepage_is_newtabpage"] as? Bool == false, let home = preferences["homepage"] as? String {
            pages.append(home)
        }
        return (template?["url"] as? String, pages)
    }

    /// The host of an address, even a search template with `{searchTerms}` in it.
    static func host(of address: String) -> String? {
        let plain = address.replacingOccurrences(of: #"\{[^}]*\}"#, with: "x", options: .regularExpression)
        return URLComponents(string: plain)?.host?.lowercased()
    }
}
