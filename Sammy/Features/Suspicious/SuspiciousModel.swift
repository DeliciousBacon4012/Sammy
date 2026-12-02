import Foundation
import Observation

/// Security › Suspicious Items: what breaks one of the fixed rules, by where it was found.
@Observable
final class SuspiciousModel {
    private(set) var findings: [SuspiciousFinding] = []
    private(set) var isScanning = false
    private(set) var hasScanned = false
    /// macOS's list of startup items couldn't be read, so they weren't checked.
    private(set) var missedStartupItems = false
    private(set) var lastScanned: Date?

    @ObservationIgnored private let finder: SuspiciousFinder

    init(finder: SuspiciousFinder) {
        self.finder = finder
    }

    /// Findings by where they were found, the ones worth a look now first in each.
    var sections: [(source: SuspiciousFinding.Source, findings: [SuspiciousFinding])] {
        SuspiciousFinding.Source.allCases.compactMap { source in
            let found = findings.filter { $0.source == source }.sorted {
                $0.isSerious != $1.isSerious ? $0.isSerious : $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            return found.isEmpty ? nil : (source, found)
        }
    }

    var seriousCount: Int { findings.filter(\.isSerious).count }

    /// Forgets findings whose program or file was quarantined.
    func forget(inside item: URL) {
        let path = Quarantine.listed(item.path)
        findings.removeAll { finding in
            [finding.program, finding.url].contains { url in
                guard let url = url.map({ Quarantine.listed($0.path) }) else { return false }
                return url == path || url.hasPrefix(path + "/")
            }
        }
    }

    /// Checks everything again; the parts run side by side.
    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }
        async let startup = finder.startupFindings()
        async let settings = finder.settingFindings()
        async let apps = finder.appFindings()
        async let extensions = finder.extensionFindings()
        async let persistence = finder.persistenceFindings()
        let startupFound = await startup
        missedStartupItems = startupFound == nil
        findings = (startupFound ?? []) + (await apps) + (await extensions) + (await settings) + (await persistence)
        lastScanned = .now
        hasScanned = true
    }
}
