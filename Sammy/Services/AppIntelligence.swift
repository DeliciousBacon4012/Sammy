import Darwin
import Foundation
import Security

/// What an app can do, read from its own files: the entitlements its signature grants, the
/// reasons it gives macOS for asking permission, the frameworks it links, the analytics and ad
/// kits built into it, what the system calls named in its code can reach, and the web addresses
/// written into it. It says what the app could do, not what it does.
nonisolated enum AppIntelligence {
    struct Report: Equatable, Sendable {
        var entitlements: [String] = []
        var asks: [Ask] = []
        /// Frameworks it carries inside itself, by name.
        var frameworks: [String] = []
        var kits: [String] = []
        var capabilities: [String] = []
        /// Sites named in its code, analytics and ad servers first.
        var hosts: [Host] = []
        /// Every host named in its code, in full, for naming the servers it talks to.
        var allHosts: [String] = []
        var isSandboxed = false

        var isEmpty: Bool { entitlements.isEmpty && asks.isEmpty && kits.isEmpty && capabilities.isEmpty && hosts.isEmpty }
    }

    /// What an app says it wants a permission for, from its NS…UsageDescription keys.
    struct Ask: Equatable, Hashable, Sendable {
        var permission: String
        var reason: String
    }

    struct Host: Equatable, Hashable, Sendable {
        var name: String
        var isTracking: Bool
    }

    /// Reads at most this much of an app's code; an Electron app carries hundreds of megabytes.
    static let maxBytes = 256 << 20
    /// More sites than this in one program means a browser engine's list, not the app's own.
    static let maxSitesPerFile = 150
    /// Reads at most this much of an Electron app's JavaScript.
    static let maxScriptBytes = 128 << 20

    /// Hosts in the order worth looking up: analytics and ad servers, then the developer's own
    /// (a word of the bundle ID in the name), then the rest; at most 400.
    static func likelyFirst(_ hosts: Set<String>, bundleID: String?) -> [String] {
        let common: Set<String> = ["com", "org", "net", "app", "apps", "mac", "macos", "desktop", "client", "helper", "github", "io"]
        let words = (bundleID ?? "").lowercased().split(separator: ".").map(String.init).filter { $0.count >= 4 && !common.contains($0) }
        func rank(_ host: String) -> Int {
            isTracking(host) ? 0 : words.contains { host.contains($0) } ? 1 : 2
        }
        // Production before staging and test servers, which often share its address.
        let testing = /(^|[.-])(staging|stage|dev|test|qa|beta|preview|sandbox)([.-]|$)/
        func isTesting(_ host: String) -> Bool { host.contains(testing) }
        return Array(hosts.sorted { first, second in
            if rank(first) != rank(second) { return rank(first) < rank(second) }
            if isTesting(first) != isTesting(second) { return !isTesting(first) }
            return first.count != second.count ? first.count < second.count : first < second
        }.prefix(400))
    }

    static func read(_ app: URL) -> Report {
        var report = Report()
        let entitlements = entitlements(of: app)
        report.isSandboxed = entitlements["com.apple.security.app-sandbox"] as? Bool == true
        report.entitlements = describe(entitlements: entitlements)
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
        report.asks = asks(fromInfo: info)
        let executable = info["CFBundleExecutable"] as? String
        var kits = Set(frameworkKits(in: app))
        var capabilities = Set<String>()
        var hosts = Set<String>()
        var frameworks = Set<String>()
        var budget = maxBytes
        for (index, file) in codeFiles(in: app, executable: executable).enumerated() where budget > 0 {
            guard let data = try? Data(contentsOf: file, options: .alwaysMapped) else { continue }
            data.withUnsafeBytes { buffer in
                guard let program = MachO.read(buffer) else { return }
                if index == 0, executable != nil {
                    frameworks.formUnion(program.libraries.compactMap(MachO.embeddedName).filter { !$0.hasPrefix("libswift") })
                }
                var named = Set<String>()
                for range in program.text where budget > 0 {
                    let part = UnsafeRawBufferPointer(rebasing: buffer[range.clamped(to: 0..<buffer.count)].prefix(budget))
                    budget -= part.count
                    kits.formUnion(markers(kitMarkers, in: part))
                    capabilities.formUnion(markers(capabilityMarkers, in: part))
                    webHosts(in: part, into: &named)
                }
                // A browser engine (Electron's Chromium, Qt WebEngine) names hundreds of sites,
                // ad servers among them, that the app itself never talks to.
                if named.count <= maxSitesPerFile { hosts.formUnion(named) }
            }
        }
        // An Electron app's own code is JavaScript, in app.asar. Its sites name the servers the
        // app talks to, but a big one also lists every package's home page, so only a short
        // list is shown.
        var scriptHosts = Set<String>()
        if let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Resources/app.asar"), options: .alwaysMapped) {
            data.withUnsafeBytes { buffer in
                let part = UnsafeRawBufferPointer(rebasing: buffer.prefix(maxScriptBytes))
                kits.formUnion(markers(kitMarkers, in: part))
                webHosts(in: part, into: &scriptHosts)
            }
        }
        if scriptHosts.count <= maxSitesPerFile { hosts.formUnion(scriptHosts) }
        report.frameworks = frameworks.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        report.kits = kits.sorted()
        report.capabilities = Capability.allCases.map(\.title).filter(capabilities.contains)
        report.hosts = group(hosts)
        report.allHosts = likelyFirst(hosts.union(scriptHosts), bundleID: info["CFBundleIdentifier"] as? String)
        return report
    }

    // MARK: Entitlements and permissions

    static func entitlements(of app: URL) -> [String: Any] {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return [:] }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSRequirementInformation), &info) == errSecSuccess,
              let info = info as? [String: Any] else { return [:] }
        return info[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:]
    }

    /// The entitlements that say something about privacy or power, in plain words.
    static func describe(entitlements: [String: Any]) -> [String] {
        let words: [(String, String)] = [
            ("com.apple.developer.endpoint-security.client", String(localized: "Watch every file and program on the Mac")),
            ("com.apple.developer.networking.networkextension", String(localized: "Filter or route network traffic")),
            ("com.apple.developer.system-extension.install", String(localized: "Install system extensions")),
            ("com.apple.security.cs.debugger", String(localized: "Debug other programs")),
            ("com.apple.security.cs.disable-library-validation", String(localized: "Load code signed by other developers")),
            ("com.apple.security.cs.allow-dyld-environment-variables", String(localized: "Let other code be loaded into it")),
            ("com.apple.security.cs.allow-unsigned-executable-memory", String(localized: "Run code it writes while running")),
            ("com.apple.security.automation.apple-events", String(localized: "Control other apps")),
            ("com.apple.security.device.camera", String(localized: "Use the camera")),
            ("com.apple.security.device.audio-input", String(localized: "Use the microphone")),
            ("com.apple.security.device.microphone", String(localized: "Use the microphone")),
            ("com.apple.security.personal-information.location", String(localized: "Know your location")),
            ("com.apple.security.personal-information.addressbook", String(localized: "Read your contacts")),
            ("com.apple.security.personal-information.calendars", String(localized: "Read your calendars")),
            ("com.apple.security.personal-information.photos-library", String(localized: "Read your photos")),
            ("com.apple.security.device.usb", String(localized: "Talk to USB devices")),
            ("com.apple.security.device.bluetooth", String(localized: "Use Bluetooth")),
            ("com.apple.security.network.server", String(localized: "Accept connections from the network")),
            ("com.apple.security.network.client", String(localized: "Connect to the internet")),
            ("com.apple.security.files.downloads.read-write", String(localized: "Read and change Downloads")),
            ("com.apple.security.files.user-selected.read-write", String(localized: "Open and save files you choose")),
        ]
        var seen = Set<String>()
        return words.filter { key, _ in entitlements[key].map { ($0 as? Bool) != false } ?? false }
            .map(\.1).filter { seen.insert($0).inserted }
    }

    static func asks(fromInfo info: [String: Any]) -> [Ask] {
        let names: [String: String] = [
            "Camera": String(localized: "Camera"), "Microphone": String(localized: "Microphone"),
            "Location": String(localized: "Location"), "LocationWhenInUse": String(localized: "Location"), "LocationAlways": String(localized: "Location"),
            "Contacts": String(localized: "Contacts"), "Calendars": String(localized: "Calendars"), "Reminders": String(localized: "Reminders"),
            "PhotoLibrary": String(localized: "Photos"), "PhotoLibraryAdd": String(localized: "Photos"),
            "AppleEvents": String(localized: "Controlling other apps"), "BluetoothAlways": String(localized: "Bluetooth"),
            "LocalNetwork": String(localized: "Local network"), "SpeechRecognition": String(localized: "Speech recognition"),
            "DesktopFolder": String(localized: "Desktop"), "DocumentsFolder": String(localized: "Documents"), "DownloadsFolder": String(localized: "Downloads"),
            "SystemAdministration": String(localized: "Administrator changes"), "ScreenCapture": String(localized: "Screen recording"),
            "CalendarsFullAccess": String(localized: "Calendars"), "CalendarsWriteOnlyAccess": String(localized: "Calendars"),
            "RemindersFullAccess": String(localized: "Reminders"), "LocationAlwaysAndWhenInUse": String(localized: "Location"),
            "BluetoothPeripheral": String(localized: "Bluetooth"), "AudioCapture": String(localized: "Sound from other apps"),
            "SystemExtension": String(localized: "System extension"), "RemovableVolumes": String(localized: "Removable drives"),
            "NetworkVolumes": String(localized: "Network drives"), "Motion": String(localized: "Motion"),
        ]
        var seen = Set<String>()
        return info.keys.sorted().compactMap { key -> Ask? in
            guard key.hasPrefix("NS"), key.hasSuffix("UsageDescription"), let reason = info[key] as? String,
                  !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let core = String(key.dropFirst(2).dropLast("UsageDescription".count))
            let permission = names[core] ?? core.replacing(/([a-z])([A-Z])/) { "\($0.1) \($0.2.lowercased())" }
            return seen.insert(permission).inserted ? Ask(permission: permission, reason: reason) : nil
        }
    }

    // MARK: Code

    /// The main program first, then the frameworks and libraries it carries.
    static func codeFiles(in app: URL, executable: String?) -> [URL] {
        var files: [URL] = []
        if let executable { files.append(app.appendingPathComponent("Contents/MacOS/\(executable)")) }
        let frameworks = app.appendingPathComponent("Contents/Frameworks")
        for item in (try? FileManager.default.contentsOfDirectory(at: frameworks, includingPropertiesForKeys: nil)) ?? [] {
            switch item.pathExtension {
            case "framework": files.append(item.appendingPathComponent(item.deletingPathExtension().lastPathComponent).resolvingSymlinksInPath())
            case "dylib": files.append(item)
            default: break
            }
        }
        return files
    }

    /// Kits named by the frameworks an app carries.
    static func frameworkKits(in app: URL) -> [String] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: app.appendingPathComponent("Contents/Frameworks").path)) ?? [])
            .map { ($0 as NSString).deletingPathExtension.lowercased() }
        return kitFrameworks.compactMap { prefix, kit in names.contains { $0.hasPrefix(prefix) } ? kit : nil }
    }

    static let kitFrameworks: [(String, String)] = [
        ("sentry", "Sentry"), ("firebase", "Firebase"), ("crashlytics", "Crashlytics"), ("mixpanel", "Mixpanel"), ("amplitude", "Amplitude"),
        ("segment", "Segment"), ("appsflyer", "AppsFlyer"), ("adjust", "Adjust"), ("branch", "Branch"), ("fbsdk", "Facebook"),
        ("appcenter", "App Center"), ("datadog", "Datadog"), ("posthog", "PostHog"), ("telemetrydeck", "TelemetryDeck"),
        ("bugsnag", "Bugsnag"), ("googleanalytics", "Google Analytics"), ("instabug", "Instabug"), ("newrelic", "New Relic"),
        ("embrace", "Embrace"), ("countly", "Countly"), ("statsig", "Statsig"), ("launchdarkly", "LaunchDarkly"),
    ]

    /// Names each kit leaves in the code that uses it.
    static let kitMarkers: [(String, String)] = [
        ("SentrySDK", "Sentry"), ("FIRApp", "Firebase"), ("FIRAnalytics", "Firebase"), ("FirebaseAnalytics", "Firebase"), ("Crashlytics", "Crashlytics"),
        ("MixpanelInstance", "Mixpanel"), ("AMPAmplitude", "Amplitude"), ("AmplitudeSwift", "Amplitude"),
        ("SEGAnalytics", "Segment"), ("AppsFlyerLib", "AppsFlyer"), ("ADJConfig", "Adjust"),
        ("BranchUniversalObject", "Branch"), ("FBSDKCoreKit", "Facebook"), ("MSACAppCenter", "App Center"),
        ("DatadogCore", "Datadog"), ("PostHogSDK", "PostHog"), ("TelemetryDeck", "TelemetryDeck"),
        ("BugsnagConfiguration", "Bugsnag"), ("GAITracker", "Google Analytics"), ("NewRelicAgent", "New Relic"),
        ("EmbraceIO", "Embrace"), ("CountlyConfig", "Countly"), ("StatsigClient", "Statsig"),
        ("GADMobileAds", "Google Mobile Ads"), ("ALSdk", "AppLovin"), ("UnityAds", "Unity Ads"),
        // The JavaScript kits Electron apps use.
        ("@sentry/", "Sentry"), ("mixpanel-browser", "Mixpanel"), ("@amplitude/", "Amplitude"), ("@segment/analytics", "Segment"),
        ("posthog-js", "PostHog"), ("@datadog/browser", "Datadog"), ("@bugsnag/", "Bugsnag"), ("@statsig/", "Statsig"),
        ("launchdarkly-js", "LaunchDarkly"), ("@fullstory/", "FullStory"), ("@hotjar/", "Hotjar"),
    ]

    enum Capability: CaseIterable {
        case macAddress, serial, hardwareID, location, keystrokes, screen, cameraMicrophone, contacts, photos, accessibility, appleEvents, runningApps, loginItems

        var title: String {
            switch self {
            case .macAddress: String(localized: "Read your Mac's hardware (MAC) address")
            case .serial: String(localized: "Read your Mac's serial number")
            case .hardwareID: String(localized: "Read your Mac's hardware ID")
            case .location: String(localized: "Ask where you are")
            case .keystrokes: String(localized: "Watch keystrokes or input devices")
            case .screen: String(localized: "Record or capture the screen")
            case .cameraMicrophone: String(localized: "Use the camera or microphone")
            case .contacts: String(localized: "Read contacts")
            case .photos: String(localized: "Read photos")
            case .accessibility: String(localized: "Control other apps through Accessibility")
            case .appleEvents: String(localized: "Send commands to other apps")
            case .runningApps: String(localized: "See which other apps are running")
            case .loginItems: String(localized: "Start itself at login")
            }
        }

        /// Whether it reads something that identifies this Mac.
        var identifiesMac: Bool { identity != nil }

        /// What it reads that identifies this Mac, for the summary.
        var identity: String? {
            switch self {
            case .macAddress: String(localized: "hardware (MAC) address")
            case .serial: String(localized: "serial number")
            case .hardwareID: String(localized: "hardware ID")
            default: nil
            }
        }
    }

    /// System calls and classes, and what using them means.
    static let capabilityMarkers: [(String, String)] = {
        let pairs: [(String, Capability)] = [
            ("IOEthernetInterface", .macAddress), ("IOMACAddress", .macAddress),
            ("IOPlatformSerialNumber", .serial), ("IOPlatformUUID", .hardwareID), ("gethostuuid", .hardwareID),
            ("CLLocationManager", .location),
            ("CGEventTapCreate", .keystrokes), ("addGlobalMonitorForEventsMatchingMask", .keystrokes), ("IOHIDManagerCreate", .keystrokes),
            ("SCStream", .screen), ("SCScreenshotManager", .screen), ("CGWindowListCreateImage", .screen), ("CGDisplayStream", .screen),
            ("AVCaptureDevice", .cameraMicrophone),
            ("CNContactStore", .contacts), ("PHPhotoLibrary", .photos),
            ("AXUIElementCreateApplication", .accessibility),
            ("AESendMessage", .appleEvents), ("NSAppleScript", .appleEvents),
            ("runningApplications", .runningApps),
            ("SMAppService", .loginItems), ("SMLoginItemSetEnabled", .loginItems), ("LSSharedFileListInsertItemURL", .loginItems),
        ]
        return pairs.map { ($0.0, $0.1.title) }
    }()

    /// The names whose marker appears in `bytes`.
    static func markers(_ markers: [(String, String)], in bytes: UnsafeRawBufferPointer) -> Set<String> {
        guard let base = bytes.baseAddress else { return [] }
        var found = Set<String>()
        for (marker, name) in markers where !found.contains(name) {
            let needle = Array(marker.utf8)
            if memmem(base, bytes.count, needle, needle.count) != nil { found.insert(name) }
        }
        return found
    }

    /// Adds the hosts of the http and https addresses in `bytes`.
    static func webHosts(in bytes: UnsafeRawBufferPointer, into hosts: inout Set<String>) {
        guard let base = bytes.baseAddress else { return }
        let count = bytes.count
        let separator = Array("://".utf8), http = Array("http".utf8), https = Array("https".utf8)
        func ends(_ text: [UInt8], at end: Int) -> Bool {
            end >= text.count && text.indices.allSatisfy { bytes[end - text.count + $0] == text[$0] }
        }
        var offset = 0
        while offset < count, hosts.count < 2_000, let hit = memmem(base + offset, count - offset, separator, separator.count) {
            let start = base.distance(to: UnsafeRawPointer(hit))
            offset = start + 3
            guard ends(http, at: start) || ends(https, at: start) else { continue }
            var end = offset
            while end < count, end - offset < 253 {
                let byte = bytes[end]
                guard (0x61...0x7A).contains(byte) || (0x41...0x5A).contains(byte) || (0x30...0x39).contains(byte) || byte == 0x2D || byte == 0x2E else { break }
                end += 1
            }
            let host = String(decoding: UnsafeRawBufferPointer(rebasing: bytes[offset..<end]), as: UTF8.self)
                .lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if isRealHost(host) { hosts.insert(host) }
            offset = end
        }
    }

    /// A name with a dot and a top-level domain of letters, not a placeholder, a standard, or Apple.
    static func isRealHost(_ host: String) -> Bool {
        let labels = host.split(separator: ".")
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2, tld.allSatisfy(\.isLetter),
              !(labels.count == 2 && labels[0] == "www") else { return false }
        let ignored = ["example.com", "example.org", "example.net", "localhost", "w3.org", "apple.com", "icloud.com", "purl.org",
                       "xmlsoap.org", "adobe.com", "openxmlformats.org", "microsoft.com", "xml.org", "json-schema.org"]
        return !ignored.contains { host == $0 || host.hasSuffix("." + $0) } && !["local", "test", "example", "invalid", "localhost", "internal", "lan"].contains(String(tld))
    }

    /// Analytics, crash-reporting, and ad servers.
    static let trackingDomains = [
        "mixpanel.com", "sentry.io", "segment.io", "segment.com", "amplitude.com", "app-measurement.com", "google-analytics.com",
        "crashlytics.com", "firebaselogging.googleapis.com", "appsflyer.com", "adjust.com", "branch.io", "graph.facebook.com",
        "appcenter.ms", "datadoghq.com", "datadoghq.eu", "posthog.com", "telemetrydeck.com", "bugsnag.com", "doubleclick.net",
        "googlesyndication.com", "googleadservices.com", "applovin.com", "unityads.unity3d.com", "newrelic.com", "nr-data.net",
        "instabug.com", "heapanalytics.com", "statsig.com", "launchdarkly.com", "countly.com", "hotjar.com", "fullstory.com",
    ]

    static func isTracking(_ host: String) -> Bool {
        // A link to a kit's documentation or home page isn't a server it reports to.
        if let first = host.split(separator: ".").first, ["docs", "www", "help", "support", "blog", "status", "dashboard"].contains(first) { return false }
        return trackingDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// One entry per site, tracking servers named in full and listed first, at most 40.
    static func group(_ hosts: Set<String>) -> [Host] {
        var sites: [String: Bool] = [:]
        for host in hosts {
            let tracking = isTracking(host)
            let name = tracking ? host : site(of: host)
            sites[name] = (sites[name] ?? false) || tracking
        }
        return Array(sites.map { Host(name: $0.key, isTracking: $0.value) }
            .sorted { $0.isTracking != $1.isTracking ? $0.isTracking : $0.name < $1.name }
            .prefix(40))
    }

    /// The site a host belongs to: its last two labels, or three for names like "example.co.uk".
    static func site(of host: String) -> String {
        let labels = host.split(separator: ".")
        let keep = labels.count >= 3 && labels[labels.count - 1].count == 2 && labels[labels.count - 2].count <= 3 ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }

    /// One to three sentences with the most telling things.
    static func summary(_ report: Report) -> String {
        var sentences: [String] = []
        let identity = Capability.allCases.filter { report.capabilities.contains($0.title) }.compactMap(\.identity)
        if !identity.isEmpty {
            sentences.append(String(localized: "Its code can read your Mac's \(identity.formatted(.list(type: .and)))."))
        }
        if report.kits.count == 1 {
            sentences.append(String(localized: "It includes \(report.kits[0]), a kit that reports how the app is used or when it crashes."))
        } else if report.kits.count > 1 {
            sentences.append(String(localized: "It includes \(report.kits.formatted(.list(type: .and))), kits that report how the app is used or when it crashes."))
        }
        let tracking = report.hosts.filter(\.isTracking).count
        if tracking > 0 {
            sentences.append(tracking == 1
                ? String(localized: "It names an analytics or ad server.")
                : String(localized: "It names \(tracking) analytics or ad servers."))
        }
        if sentences.isEmpty {
            sentences.append(report.isSandboxed
                ? String(localized: "Nothing in its code points to tracking, and macOS keeps it in a sandbox.")
                : String(localized: "Nothing in its code points to tracking or reading what identifies your Mac."))
        }
        return sentences.joined(separator: " ")
    }
}

/// Just enough of the Mach-O format to find what a program links and the parts that hold names
/// and text, skipping the machine code.
nonisolated enum MachO {
    struct Program {
        var libraries: [String] = []
        /// Byte ranges, in the file, of names and text.
        var text: [Range<Int>] = []
    }

    static func read(_ file: UnsafeRawBufferPointer) -> Program? {
        guard let magic = u32(file, 0) else { return nil }
        switch magic {
        case 0xBEBA_FECA, 0xBFBA_FECA:
            // Universal: the Apple silicon slice, else the first.
            let is64 = magic == 0xBFBA_FECA
            guard let count = u32(file, 4, big: true), count > 0, count < 16 else { return nil }
            let size = is64 ? 32 : 20
            var slices: [(cpu: UInt32, offset: Int, size: Int)] = []
            for index in 0..<Int(count) {
                let at = 8 + index * size
                guard let cpu = u32(file, at, big: true) else { return nil }
                let offset = is64 ? u64(file, at + 8, big: true).map { Int(clamping: $0) } : u32(file, at + 8, big: true).map(Int.init)
                let length = is64 ? u64(file, at + 16, big: true).map { Int(clamping: $0) } : u32(file, at + 12, big: true).map(Int.init)
                guard let offset, let length, length > 0, offset <= file.count - length else { return nil }
                slices.append((cpu, offset, length))
            }
            guard let slice = slices.first(where: { $0.cpu == 0x0100_000C }) ?? slices.first else { return nil }
            return thin(file, at: slice.offset, size: slice.size)
        case 0xFEED_FACF:
            return thin(file, at: 0, size: file.count)
        default:
            return nil
        }
    }

    /// A 64-bit program starting at `start`.
    private static func thin(_ file: UnsafeRawBufferPointer, at start: Int, size: Int) -> Program? {
        guard u32(file, start) == 0xFEED_FACF, let commands = u32(file, start + 16) else { return nil }
        var program = Program()
        let end = start + size
        func add(_ offset: UInt32?, _ length: UInt32?) {
            guard let offset, let length, length > 0 else { return }
            let lower = start + Int(offset), upper = lower + Int(length)
            if upper <= end { program.text.append(lower..<upper) }
        }
        var at = start + 32
        for _ in 0..<min(Int(commands), 4_096) {
            guard let command = u32(file, at), let commandSize = u32(file, at + 4), commandSize >= 8 else { break }
            switch command {
            case 0x19: // LC_SEGMENT_64
                if name(file, at + 8, length: 16) == "__TEXT", let sections = u32(file, at + 64) {
                    for index in 0..<min(Int(sections), 256) {
                        let section = at + 72 + index * 80
                        guard let flags = u32(file, section + 64), let length = u64(file, section + 40) else { break }
                        // Skip machine code.
                        if flags & 0x8000_0000 == 0, flags & 0x400 == 0 { add(u32(file, section + 48), UInt32(clamping: length)) }
                    }
                }
            case 0x2: // LC_SYMTAB: the names of everything it calls from other libraries.
                add(u32(file, at + 16), u32(file, at + 20))
            case 0x8000_0034: // LC_DYLD_CHAINED_FIXUPS
                add(u32(file, at + 8), u32(file, at + 12))
            case 0x22, 0x8000_0022: // LC_DYLD_INFO(_ONLY): bind, weak bind, lazy bind
                add(u32(file, at + 16), u32(file, at + 20))
                add(u32(file, at + 24), u32(file, at + 28))
                add(u32(file, at + 32), u32(file, at + 36))
            case 0xC, 0x8000_0018, 0x8000_001F, 0x20, 0x8000_0023: // the LC_*_DYLIB commands
                if let offset = u32(file, at + 8), offset < commandSize,
                   let library = name(file, at + Int(offset), length: Int(commandSize - offset)) {
                    program.libraries.append(library)
                }
            default:
                break
            }
            at += Int(commandSize)
            guard at < end else { break }
        }
        return program
    }

    /// The name of a framework or library the app carries itself, from a path like
    /// "@rpath/Sentry.framework/Versions/A/Sentry"; nil for the system's.
    static func embeddedName(_ library: String) -> String? {
        guard library.hasPrefix("@") else { return nil }
        if let framework = library.split(separator: "/").first(where: { $0.hasSuffix(".framework") }) {
            return String(framework.dropLast(".framework".count))
        }
        return ((library as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private static func u32(_ file: UnsafeRawBufferPointer, _ offset: Int, big: Bool = false) -> UInt32? {
        guard offset >= 0, offset <= file.count - 4 else { return nil }
        let value = file.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
        return big ? UInt32(bigEndian: value) : UInt32(littleEndian: value)
    }

    private static func u64(_ file: UnsafeRawBufferPointer, _ offset: Int, big: Bool = false) -> UInt64? {
        guard offset >= 0, offset <= file.count - 8 else { return nil }
        let value = file.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
        return big ? UInt64(bigEndian: value) : UInt64(littleEndian: value)
    }

    /// A C string of at most `length` bytes.
    private static func name(_ file: UnsafeRawBufferPointer, _ offset: Int, length: Int) -> String? {
        guard offset >= 0, length > 0, offset <= file.count - length else { return nil }
        let bytes = UnsafeRawBufferPointer(rebasing: file[offset..<(offset + length)])
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}

/// Reports by app, read once off the main thread.
@MainActor
enum AppIntelligenceCache {
    private static var reports: [String: AppIntelligence.Report] = [:]

    static func report(for app: URL) async -> AppIntelligence.Report {
        let modified = (try? app.appendingPathComponent("Contents/Info.plist").resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let key = "\(app.path)|\(modified?.timeIntervalSince1970 ?? 0)"
        if let report = reports[key] { return report }
        let report = await read(app)
        reports[key] = report
        return report
    }

    @concurrent private static func read(_ app: URL) async -> AppIntelligence.Report {
        AppIntelligence.read(app)
    }
}
