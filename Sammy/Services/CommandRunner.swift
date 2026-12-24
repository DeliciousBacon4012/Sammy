import Foundation
import OSLog

/// The only programs Sammy runs, by full path. Nothing goes through a shell.
nonisolated enum Tool: String, CaseIterable, Sendable {
    case socketfilterfw = "/usr/libexec/ApplicationFirewall/socketfilterfw"
    case spctl = "/usr/sbin/spctl"
    case pmset = "/usr/bin/pmset"
    case networksetup = "/usr/sbin/networksetup"
    case netstat = "/usr/sbin/netstat"
    case lsof = "/usr/sbin/lsof"
    case nvram = "/usr/sbin/nvram"
    case sysadminctl = "/usr/sbin/sysadminctl"
    case launchctl = "/bin/launchctl"
    case scutil = "/usr/sbin/scutil"
    case fdesetup = "/usr/bin/fdesetup"
    case csrutil = "/usr/bin/csrutil"
    /// Restarts the Dock, Finder, and the menu bar, which macOS relaunches at once.
    case killall = "/usr/bin/killall"
    /// Runs an admin batch after the standard administrator password dialog.
    case osascript = "/usr/bin/osascript"
    /// Reads and changes Printer Sharing.
    case cupsctl = "/usr/sbin/cupsctl"
    case assetCacheManager = "/usr/bin/AssetCacheManagerUtil"
    /// Lists simulators. Xcode installs it; the `simctl` inside Xcode is a script that may run
    /// Xcode's first-launch setup, so Sammy runs this one directly.
    case simctl = "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl"
    /// Lists app extensions, like Safari's.
    case pluginkit = "/usr/bin/pluginkit"
    /// Lists the files an installer package put on the Mac.
    case pkgutil = "/usr/sbin/pkgutil"
    /// Reads, and as root changes, a network interface's hardware address.
    case ifconfig = "/sbin/ifconfig"
    /// Lists what starts on its own (`dumpbtm`): login items, agents, and daemons.
    case sfltool = "/usr/bin/sfltool"
    /// Resets an app's privacy permission, so it has to ask again.
    case tccutil = "/usr/bin/tccutil"
    /// Lists configuration profiles and whether an organization manages the Mac.
    case profiles = "/usr/bin/profiles"
    /// Suspicious Items: only `-l`, which lists your own cron jobs.
    case crontab = "/usr/bin/crontab"
    /// Suspicious Items: lists queued at jobs.
    case atq = "/usr/bin/atq"
    /// Suspicious Items: only `list`.
    case systemextensionsctl = "/usr/bin/systemextensionsctl"
    /// Suspicious Items: only `dump-trust-settings`, which reads which certificates were trusted by hand.
    case security = "/usr/bin/security"
    /// Processes: one sample of each process's bytes in and out (`-P -L 1 -x`), which needs no administrator.
    case nettop = "/usr/bin/nettop"
    /// Lists local Time Machine snapshots (`listlocalsnapshots`, read-only).
    case tmutil = "/usr/bin/tmutil"
    /// Maintenance: Verify Startup Disk, read-only.
    case diskutil = "/usr/sbin/diskutil"
    /// Maintenance: Rebuild Launch Services, the database behind Open With.
    case lsregister = "/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister"
    /// Unpacks a downloaded update's zip archive.
    case ditto = "/usr/bin/ditto"
    /// Opens a downloaded update's disk image, read-only and hidden from Finder, and closes it.
    case hdiutil = "/usr/bin/hdiutil"
    /// Encrypted DNS: only the list of installed profiles, which `profiles` hides without an administrator.
    case systemProfiler = "/usr/sbin/system_profiler"
    /// Wipe Traces: only `-r cache`, which empties Quick Look's saved previews.
    case qlmanage = "/usr/bin/qlmanage"
    /// Homebrew on Apple silicon, when it's installed: only `outdated --cask` is run.
    case brew = "/opt/homebrew/bin/brew"
    /// Homebrew on an Intel Mac.
    case brewIntel = "/usr/local/bin/brew"
}

nonisolated struct CommandOutput: Hashable, Sendable {
    let status: Int32
    /// Standard output and standard error together, since some tools answer on either.
    let text: String
}

nonisolated protocol CommandRunning: Sendable {
    /// Nil when the tool couldn't be started or didn't finish in time.
    func run(_ tool: Tool, _ arguments: [String]) async -> CommandOutput?
}

/// Runs nothing and answers nothing, for dry runs where a tool must never run.
nonisolated struct NoCommandRunner: CommandRunning {
    func run(_ tool: Tool, _ arguments: [String]) async -> CommandOutput? { nil }
}

nonisolated struct ProcessRunner: CommandRunning {
    /// Status checks answer at once; anything slower is stuck.
    var timeout: Duration = .seconds(5)
    /// Added to Sammy's own environment, for tools like Homebrew that read settings from it.
    var environment: [String: String] = [:]

    private static let watchdogs = DispatchQueue(label: "Sammy.CommandTimeouts", qos: .userInitiated)

    /// Waits on a thread of its own, so tools that hang never use up the threads the rest of
    /// Sammy, and the time limit, run on.
    func run(_ tool: Tool, _ arguments: [String]) async -> CommandOutput? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runAndWait(tool, arguments))
            }
        }
    }

    private func runAndWait(_ tool: Tool, _ arguments: [String]) -> CommandOutput? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool.rawValue)
        process.arguments = arguments
        if !environment.isEmpty {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            Log.settings.error("Couldn't run \(tool.rawValue, privacy: .public): \(error.logCode, privacy: .public)")
            return nil
        }
        let watchdog = DispatchSource.makeTimerSource(queue: Self.watchdogs)
        watchdog.setEventHandler { process.terminate() }
        watchdog.schedule(deadline: .now() + timeout / .seconds(1))
        watchdog.activate()
        // Reading to the end also waits for the tool to exit, without filling the pipe.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        guard process.terminationReason == .exit else { return nil }
        return CommandOutput(status: process.terminationStatus, text: String(decoding: data, as: UTF8.self))
    }
}
