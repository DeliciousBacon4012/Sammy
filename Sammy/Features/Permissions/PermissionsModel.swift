import AppKit
import Observation

/// Privacy › App Permissions: every app's answer for each privacy permission, with Reset to
/// make an app ask again.
@Observable
final class PermissionsModel {
    private(set) var grants: [PermissionGrant] = []
    /// Where each app is, by bundle ID, for its name and icon. Missing for apps that are gone.
    private(set) var apps: [String: URL] = [:]
    private(set) var isReading = false
    private(set) var hasRead = false
    /// The databases couldn't be opened: Sammy needs Full Disk Access.
    private(set) var needsAccess = false
    private(set) var resetting: Set<String> = []
    var errorMessage: String?

    @ObservationIgnored private let reader: PermissionsReader
    @ObservationIgnored private let resetter: PermissionReset

    init(reader: PermissionsReader, resetter: PermissionReset) {
        self.reader = reader
        self.resetter = resetter
    }

    /// The answers by permission, in the order permissions are listed, allowed ones first.
    var sections: [(permission: Permission, grants: [PermissionGrant])] {
        Permission.allCases.compactMap { permission in
            let grants = grants.filter { $0.permission == permission }.sorted {
                $0.isAllowed != $1.isAllowed ? $0.isAllowed : name(of: $0).localizedStandardCompare(name(of: $1)) == .orderedAscending
            }
            return grants.isEmpty ? nil : (permission, grants)
        }
    }

    /// One app's answers, in the order permissions are listed, for the app inspector.
    func grants(for bundleID: String) -> [PermissionGrant] {
        let order = Dictionary(uniqueKeysWithValues: Permission.allCases.enumerated().map { ($1, $0) })
        return grants.filter { $0.client == bundleID }.sorted {
            order[$0.permission, default: 0] != order[$1.permission, default: 0]
                ? order[$0.permission, default: 0] < order[$1.permission, default: 0]
                : (targetName(of: $0) ?? "").localizedStandardCompare(targetName(of: $1) ?? "") == .orderedAscending
        }
    }

    var allowedCount: Int { grants.filter(\.isAllowed).count }
    var appCount: Int { Set(grants.map(\.client)).count }

    /// The app's name, or the program's name for a path, or the bundle ID of an app that's gone.
    func name(of grant: PermissionGrant) -> String {
        if grant.isPath { return URL(fileURLWithPath: grant.client).lastPathComponent }
        return apps[grant.client].map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? grant.client
    }

    /// The app Automation lets it control, by name.
    func targetName(of grant: PermissionGrant) -> String? {
        grant.target.map { target in apps[target].map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? target }
    }

    func read() async {
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }
        guard let found = await reader.read() else {
            needsAccess = true
            hasRead = true
            return
        }
        needsAccess = false
        apps = await Self.locate(Set(found.flatMap { [$0.client, $0.target].compactMap(\.self) }.filter(AdminCommand.isBundleID)))
        grants = found
        hasRead = true
    }

    /// Makes the app ask again. A dry run changes nothing, so it only drops the row until the next read.
    func reset(_ grant: PermissionGrant) async {
        guard grant.canReset, !resetting.contains(grant.id) else { return }
        resetting.insert(grant.id)
        defer { resetting.remove(grant.id) }
        guard await resetter.reset(grant) else {
            errorMessage = String(localized: "\(name(of: grant))'s \(PermissionsView.title(grant.permission)) permission couldn't be reset.")
            return
        }
        if resetter.isDryRun {
            grants.removeAll { $0.id == grant.id }
        } else {
            await read()
        }
    }

    @concurrent private static func locate(_ bundleIDs: Set<String>) async -> [String: URL] {
        var apps: [String: URL] = [:]
        for id in bundleIDs {
            apps[id] = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        }
        return apps
    }
}
