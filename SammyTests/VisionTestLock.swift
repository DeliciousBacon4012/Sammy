import Foundation

/// Xcode runs test classes side by side in separate processes, and the Neural Engine refuses
/// Vision work when several processes ask at once, however long each waits and tries again.
/// Tests that use Vision hold this lock, a file in the shared temporary folder, so they take
/// turns. Call `release()` when done; macOS also lets go of it if the process ends.
nonisolated final class VisionTestLock: Sendable {
    private let descriptor: Int32

    init() {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("SammyTests-Vision.lock").path
        descriptor = open(path, O_CREAT | O_RDWR, 0o600)
        flock(descriptor, LOCK_EX)
    }

    func release() {
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }
}
