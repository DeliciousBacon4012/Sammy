import Foundation

/// A folder developer tools fill and fill again: build products, caches, simulators that can't
/// run anymore, and downloaded packages. Each one comes back when it's needed.
nonisolated struct DeveloperItem: Identifiable, Hashable, Sendable {
    nonisolated enum Kind: Int, CaseIterable, Identifiable, Sendable {
        case xcode, simulators, packages

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .xcode: String(localized: "Xcode")
            case .simulators: String(localized: "Simulators")
            case .packages: String(localized: "Package Managers")
            }
        }
    }

    let url: URL
    let kind: Kind
    let title: String
    /// What it holds, and what clearing it costs.
    let detail: String
    /// Costly to make again, so it starts unticked.
    var keepsByDefault = false

    var id: URL { url }

    /// How Clean Up's shared Trash and Put Back see it.
    var leftover: Leftover { Leftover(url: url, kind: .caches) }
}

/// Finds the developer folders on this Mac worth clearing. Only folders that hold files are listed.
nonisolated enum DeveloperFiles {
    /// Every folder Sammy knows, under the user's home, in the order they're listed.
    static func candidates(home: URL) -> [DeveloperItem] {
        let library = home.appendingPathComponent("Library")
        let xcode = library.appendingPathComponent("Developer/Xcode")
        let caches = library.appendingPathComponent("Caches")
        func item(_ url: URL, _ kind: DeveloperItem.Kind, _ title: String, _ detail: String, keeps: Bool = false) -> DeveloperItem {
            DeveloperItem(url: url, kind: kind, title: title, detail: detail, keepsByDefault: keeps)
        }
        var items = [
            item(xcode.appendingPathComponent("DerivedData"), .xcode, String(localized: "Derived Data"),
                 String(localized: "Build products and indexes. Xcode builds them again when a project opens.")),
            item(xcode.appendingPathComponent("UserData/Previews"), .xcode, String(localized: "Previews"),
                 String(localized: "Builds for SwiftUI previews, made again when a preview runs.")),
            item(xcode.appendingPathComponent("DocumentationCache"), .xcode, String(localized: "Documentation Cache"),
                 String(localized: "Downloaded documentation, fetched again when you read it.")),
            item(caches.appendingPathComponent("com.apple.dt.Xcode"), .xcode, String(localized: "Xcode Caches"),
                 String(localized: "Xcode's own caches.")),
        ]
        for platform in ["iOS", "watchOS", "tvOS", "visionOS", "macOS"] {
            items.append(item(xcode.appendingPathComponent("\(platform) DeviceSupport"), .xcode, String(localized: "\(platform) Device Support"),
                              String(localized: "Debug symbols from your devices. Xcode copies them again, slowly, when a device connects."), keeps: true))
        }
        items += [
            item(xcode.appendingPathComponent("Archives"), .xcode, String(localized: "Archives"),
                 String(localized: "Builds you archived. Needed to read crash reports from apps you shipped."), keeps: true),
            item(library.appendingPathComponent("Developer/CoreSimulator/Caches"), .simulators, String(localized: "Simulator Caches"),
                 String(localized: "Shared caches the simulators build again when they start.")),
        ]
        let packages: [(URL, String)] = [
            (caches.appendingPathComponent("Homebrew"), "Homebrew"),
            (home.appendingPathComponent(".npm/_cacache"), "npm"),
            (caches.appendingPathComponent("Yarn"), "Yarn"),
            (caches.appendingPathComponent("pnpm"), "pnpm"),
            (home.appendingPathComponent(".bun/install/cache"), "Bun"),
            (caches.appendingPathComponent("pip"), "pip"),
            (caches.appendingPathComponent("CocoaPods"), "CocoaPods"),
            (caches.appendingPathComponent("org.swift.swiftpm"), String(localized: "Swift Packages")),
            (caches.appendingPathComponent("org.carthage.CarthageKit"), "Carthage"),
            (home.appendingPathComponent(".gradle/caches"), "Gradle"),
            (caches.appendingPathComponent("go-build"), String(localized: "Go Builds")),
            (home.appendingPathComponent(".cargo/registry/cache"), "Cargo"),
        ]
        items += packages.map { url, name in
            item(url, .packages, name, String(localized: "Downloaded packages, fetched again when a project needs them."))
        }
        return items
    }

    /// The candidates and simulators that can't run, by tool, where their folder holds at least one file.
    static func find(home: URL, unavailableSimulators: [DeveloperItem]) -> [DeveloperItem] {
        let found = (candidates(home: home) + unavailableSimulators).filter { holdsFiles($0.url) }
        return DeveloperItem.Kind.allCases.flatMap { kind in found.filter { $0.kind == kind } }
    }

    /// Simulators whose runtime is gone, from `simctl list devices unavailable -j`. Each one's
    /// folder must sit right inside the simulators' Devices folder and carry its own ID, so
    /// nothing else can be offered by mistake.
    static func unavailableSimulators(fromJSON text: String, home: URL) -> [DeveloperItem] {
        // simctl may print a warning ahead of the JSON.
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"),
              let data = String(text[start...end]).data(using: .utf8),
              let list = try? JSONDecoder().decode(SimulatorList.self, from: data)
        else { return [] }
        let devices = home.appendingPathComponent("Library/Developer/CoreSimulator/Devices").standardizedFileURL
        return list.devices
            .flatMap { runtime, devices in devices.map { (runtime: runtime, device: $0) } }
            .compactMap { runtime, device in
                guard device.isAvailable == false, let dataPath = device.dataPath else { return nil }
                let folder = URL(fileURLWithPath: dataPath).deletingLastPathComponent().standardizedFileURL
                guard folder.lastPathComponent == device.udid,
                      folder.deletingLastPathComponent().path == devices.path
                else { return nil }
                let version = runtimeName(runtime)
                return DeveloperItem(
                    url: folder,
                    kind: .simulators,
                    title: version.map { "\(device.name) (\($0))" } ?? device.name,
                    detail: version.map { String(localized: "Its \($0) runtime isn't installed, so it can't start.") }
                        ?? String(localized: "Its runtime isn't installed, so it can't start.")
                )
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// "iOS 16.4" from "com.apple.CoreSimulator.SimRuntime.iOS-16-4".
    static func runtimeName(_ identifier: String) -> String? {
        guard let last = identifier.split(separator: ".").last else { return nil }
        let parts = last.split(separator: "-").map(String.init)
        guard let platform = parts.first else { return nil }
        let version = parts.dropFirst().prefix { Int($0) != nil }
        guard !version.isEmpty else { return nil }
        let name = platform == "xrOS" ? "visionOS" : platform
        return "\(name) \(version.joined(separator: "."))"
    }

    /// Whether a folder holds a file anywhere inside. Empty folders aren't worth a row.
    static func holdsFiles(_ url: URL) -> Bool {
        guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey]) else { return false }
        for case let file as URL in files where (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            return true
        }
        return false
    }

    private struct SimulatorList: Decodable {
        let devices: [String: [Device]]

        struct Device: Decodable {
            let name: String
            let udid: String
            let dataPath: String?
            let isAvailable: Bool?
        }
    }
}
