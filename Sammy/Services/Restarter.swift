import AppKit
import OSLog

/// Restarts the Mac the way the Apple menu's Restart does: apps are asked to quit, so they can
/// save their work, and any of them can still stop it.
nonisolated protocol MacRestarting: Sendable {
    /// Whether macOS took the request.
    func restart() async -> Bool
}

nonisolated struct LoginWindowRestarter: MacRestarting {
    @concurrent
    func restart() async -> Bool {
        // loginwindow carries out Restart for the whole Mac.
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.loginwindow")
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAERestart),
            targetDescriptor: target,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        do {
            _ = try event.sendEvent(options: [.noReply], timeout: 10)
            return true
        } catch {
            Log.apply.error("Couldn't ask macOS to restart: \(error.logCode, privacy: .public)")
            return false
        }
    }
}

/// For `-SammyDryRun 1`: logs the restart it would ask for.
nonisolated struct DryRunRestarter: MacRestarting {
    func restart() async -> Bool {
        Log.apply.info("Dry run: would restart the Mac")
        return true
    }
}
