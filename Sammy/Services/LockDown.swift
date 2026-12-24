import AppKit
import CoreWLAN
import Darwin
import Foundation
import OSLog

/// Does each Lock Down step on the Mac. Returns whether it worked.
protocol LockDownActing: Sendable {
    func run(_ step: LockDownStep, quitting apps: [String]) async -> Bool
}

/// The real steps. Locking and Bluetooth use the same private calls as macOS's own menu items
/// (`SACLockScreenImmediate`, `IOBluetoothPreferenceSetControllerPowerState`), looked up when
/// needed, so a macOS without them only fails that step.
nonisolated struct LiveLockDown: LockDownActing {
    func run(_ step: LockDownStep, quitting apps: [String]) async -> Bool {
        switch step {
        case .quitApps: await Self.quit(apps)
        case .ejectDisks: await Self.ejectDisks()
        case .clearClipboard: await MainActor.run { NSPasteboard.general.clearContents(); return true }
        case .turnOffWiFi: Self.turnOffWiFi()
        case .turnOffBluetooth: Self.turnOffBluetooth()
        case .lockScreen: Self.lockScreen()
        }
    }

    /// Asks each app to quit, as Quit in its menu does; one with unsaved work can still ask. Waits
    /// up to five seconds for them, so their disks can be ejected, and says whether all of them did.
    @MainActor private static func quit(_ bundleIDs: [String]) async -> Bool {
        let apps = bundleIDs.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
        for app in apps { app.terminate() }
        for _ in 0..<50 where !apps.allSatisfy(\.isTerminated) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return apps.allSatisfy(\.isTerminated)
    }

    @concurrent private static func ejectDisks() async -> Bool {
        let keys: [URLResourceKey] = [.volumeIsRootFileSystemKey, .volumeIsInternalKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsLocalKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var allEjected = true
        for volume in volumes {
            guard let values = try? volume.resourceValues(forKeys: Set(keys)) else { continue }
            let eject = shouldEject(
                isRoot: values.volumeIsRootFileSystem ?? true,
                isInternal: values.volumeIsInternal ?? true,
                isEjectable: values.volumeIsEjectable ?? false,
                isRemovable: values.volumeIsRemovable ?? false,
                isLocal: values.volumeIsLocal ?? true
            )
            guard eject else { continue }
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: volume)
            } catch {
                allEjected = false
                Log.app.error("Lock Down couldn't eject a disk: \(error.logCode, privacy: .public)")
            }
        }
        return allEjected
    }

    /// External drives, memory cards, disk images, and network shares; never the startup disk or
    /// other internal volumes.
    static func shouldEject(isRoot: Bool, isInternal: Bool, isEjectable: Bool, isRemovable: Bool, isLocal: Bool) -> Bool {
        guard !isRoot else { return false }
        return isEjectable || isRemovable || !isInternal || !isLocal
    }

    private static func turnOffWiFi() -> Bool {
        guard let wifi = CWWiFiClient.shared().interface() else { return true }
        do {
            try wifi.setPower(false)
            return true
        } catch {
            Log.app.error("Lock Down couldn't turn off Wi-Fi: \(error.logCode, privacy: .public)")
            return false
        }
    }

    private static func turnOffBluetooth() -> Bool {
        typealias SetPower = @convention(c) (Int32) -> Void
        guard let set: SetPower = symbol("IOBluetoothPreferenceSetControllerPowerState", in: "/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth") else { return false }
        set(0)
        return true
    }

    private static func lockScreen() -> Bool {
        typealias Lock = @convention(c) () -> Int32
        if let lock: Lock = symbol("SACLockScreenImmediate", in: "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login") {
            _ = lock()
            return true
        }
        // Sleeping the display locks it when the Mac asks for the password right away.
        let pmset = Process()
        pmset.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        pmset.arguments = ["displaysleepnow"]
        return (try? pmset.run()) != nil
    }

    private static func symbol<T>(_ name: String, in library: String) -> T? {
        guard let handle = dlopen(library, RTLD_LAZY), let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }
}

/// A dry run changes nothing; it logs each step.
nonisolated struct DryRunLockDown: LockDownActing {
    func run(_ step: LockDownStep, quitting apps: [String]) async -> Bool {
        Log.app.info("Dry run: Lock Down would \(step.rawValue, privacy: .public)\(step == .quitApps ? " " + apps.joined(separator: ", ") : "", privacy: .public)")
        return true
    }
}
