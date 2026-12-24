import Darwin
import Foundation

/// The parts of quarantining that only read: what to move, what starts it, and what's running
/// from it. `QuarantineModel` does the moving.
nonisolated enum Quarantine {
    static let folder = URL.applicationSupportDirectory.appendingPathComponent("Sammy/Quarantine", isDirectory: true)
    static let dryRunFolder = FileManager.default.temporaryDirectory.appendingPathComponent("Sammy Dry Run Quarantine", isDirectory: true)

    private static let bundleExtensions: Set<String> = ["app", "framework", "bundle", "plugin", "appex", "xpc", "kext", "prefpane", "saver", "qlgenerator", "mdimporter"]

    /// What to move for a file that was found: the outermost app or bundle it's inside, so the
    /// whole program goes, or the file itself.
    static func wholeItem(for url: URL) -> URL {
        var path: [String] = []
        for component in URL(fileURLWithPath: listed(url.path)).pathComponents {
            path.append(component)
            if bundleExtensions.contains((component as NSString).pathExtension.lowercased()) {
                return URL(fileURLWithPath: NSString.path(withComponents: path))
            }
        }
        return URL(fileURLWithPath: listed(url.path))
    }

    /// The path as macOS lists it (/private/var, not /var), without following a link at the end.
    static func listed(_ path: String) -> String {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let parent = url.deletingLastPathComponent().path
        guard parent != url.path else { return url.path }
        return (VolumeWalker.realPath(parent) as NSString).appendingPathComponent(url.lastPathComponent)
    }

    /// macOS itself, folders that hold other things, and Sammy are never moved.
    static func isRefused(_ url: URL, home: URL) -> Bool {
        let path = listed(url.path)
        if MalwarePlaces.isSystem(path + (path.hasSuffix("/") ? "" : "/")) || MalwarePlaces.isSystem(path) { return true }
        let protected = ["/", "/Applications", "/Library", "/Users", "/Users/Shared", "/private", "/private/tmp", "/private/var", "/tmp", "/var", "/opt", "/usr", "/usr/local",
                         home.path] + ["Applications", "Library", "Library/LaunchAgents", "Library/Application Support", "Desktop", "Documents", "Downloads"].map { home.appendingPathComponent($0).path }
            + ["/Library/LaunchAgents", "/Library/LaunchDaemons", "/Library/Application Support"]
        // Sammy never quarantines itself.
        let sammy = listed(Bundle.main.bundleURL.path)
        return protected.map(listed).contains(path) || path.hasPrefix(listed(folder.path)) || path == sammy || sammy.hasPrefix(path + "/")
    }

    static func launchFolders(home: URL) -> [URL] {
        [home.appendingPathComponent("Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchDaemons")]
    }

    /// Launch agents and daemons in these folders that start something inside `item`, or that
    /// are `item`.
    static func jobs(starting item: URL, in folders: [URL]) -> [LaunchJob] {
        let itemPath = VolumeWalker.realPath(item.path)
        var found: [LaunchJob] = []
        for folder in folders {
            let plists = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for plist in plists where plist.pathExtension == "plist" {
                guard let job = NSDictionary(contentsOf: plist) else { continue }
                let arguments = job["ProgramArguments"] as? [String] ?? []
                let program = job["Program"] as? String ?? arguments.first ?? ""
                let isItem = VolumeWalker.realPath(plist.path) == itemPath
                // Any argument counts: a job can run a script inside the item through /bin/sh.
                let startsItem = ([program] + arguments).contains { path in
                    guard path.hasPrefix("/") else { return false }
                    let resolved = VolumeWalker.realPath(path)
                    return resolved == itemPath || resolved.hasPrefix(itemPath + "/")
                }
                guard isItem || startsItem else { continue }
                found.append(LaunchJob(plist: plist, label: job["Label"] as? String, program: program,
                                       isDaemon: folder.lastPathComponent == "LaunchDaemons"))
            }
        }
        return found
    }

    /// Processes running a program inside `item`.
    static func processes(inside item: URL, running: [(pid: pid_t, path: String)] = MalwarePlaces.runningProcesses()) -> [pid_t] {
        let itemPath = VolumeWalker.realPath(item.path)
        return running.filter { $0.path == itemPath || $0.path.hasPrefix(itemPath + "/") }.map(\.pid)
    }

    /// Asks each process to quit, waits up to two seconds, then makes the ones still running
    /// stop. Processes another user runs can't be stopped this way; stopping their launch job does.
    static func stop(_ pids: [pid_t]) {
        guard !pids.isEmpty else { return }
        for pid in pids { kill(pid, SIGTERM) }
        for _ in 0..<20 {
            if pids.allSatisfy({ kill($0, 0) != 0 }) { return }
            usleep(100_000)
        }
        for pid in pids where kill(pid, 0) == 0 { kill(pid, SIGKILL) }
    }
}
