import Foundation
import OSLog
import SQLite3

/// Reads which apps have which privacy permissions from macOS's two permission databases, this
/// user's and the whole Mac's. Both are protected, so this needs Full Disk Access.
nonisolated struct PermissionsReader: Sendable {
    var databases = [
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db"),
        URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC/TCC.db"),
    ]

    /// Every answer apps have been given, allowed or denied. Nil when no database can be read,
    /// which is what happens without Full Disk Access. macOS 27 keeps everyone's answers in the
    /// Mac's database and has no file for this user, so one that's missing is skipped.
    @concurrent
    func read() async -> [PermissionGrant]? {
        var grants: [PermissionGrant]?
        for url in databases {
            guard let found = Self.grants(in: url) else { continue }
            grants = (grants ?? []) + found
        }
        return grants
    }

    /// Reads only the columns Sammy needs, so a change to the rest of the table doesn't matter.
    /// Answers still waiting (1), and permissions Sammy doesn't list, are left out.
    static func grants(in url: URL) -> [PermissionGrant]? {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let database else {
            Log.settings.info("Can't read \(url.lastPathComponent, privacy: .public)")
            return nil
        }
        sqlite3_busy_timeout(database, 2_000)
        var statement: OpaquePointer?
        let sql = "SELECT service, client, client_type, auth_value, last_modified, indirect_object_identifier FROM access"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            Log.settings.error("The permission database isn't laid out as expected: \(url.lastPathComponent, privacy: .public)")
            return nil
        }
        defer { sqlite3_finalize(statement) }
        var grants: [PermissionGrant] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let permission = text(statement, 0).flatMap(Permission.init(rawValue:)),
                  let client = text(statement, 1)
            else { continue }
            let value = sqlite3_column_int(statement, 3)
            guard value != 1 else { continue }
            let modified = sqlite3_column_int64(statement, 4)
            let target = text(statement, 5).flatMap { $0 == "UNUSED" || $0.isEmpty ? nil : $0 }
            grants.append(PermissionGrant(
                permission: permission,
                client: client,
                isPath: sqlite3_column_int(statement, 2) == 1,
                isAllowed: value == 2 || value == 3,
                isLimited: value == 3,
                changed: modified > 0 ? Date(timeIntervalSince1970: TimeInterval(modified)) : nil,
                target: permission == .automation ? target : nil
            ))
        }
        return grants
    }

    private static func text(_ statement: OpaquePointer?, _ column: Int32) -> String? {
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }
}

/// Resets an app's answer with `tccutil reset`, Apple's own tool, so the app has to ask again
/// next time. A dry run logs and changes nothing.
nonisolated struct PermissionReset: Sendable {
    var commands: any CommandRunning
    var isDryRun: Bool

    @concurrent
    func reset(_ grant: PermissionGrant) async -> Bool {
        guard grant.canReset else { return false }
        let arguments = ["reset", grant.permission.serviceName, grant.client]
        if isDryRun {
            Log.apply.info("Dry run: would run tccutil \(arguments.joined(separator: " "), privacy: .public)")
            return true
        }
        guard let output = await commands.run(.tccutil, arguments), output.status == 0 else {
            Log.apply.error("tccutil couldn't reset \(grant.permission.serviceName, privacy: .public) for \(grant.client, privacy: .public)")
            return false
        }
        return true
    }
}
