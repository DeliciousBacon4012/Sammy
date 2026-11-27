import Foundation

/// Vision on the Neural Engine sometimes refuses while other work is using it: another Sammy
/// feature, another app, or tests side by side. Tries again with growing waits, about five
/// seconds in all, before giving up.
nonisolated enum VisionRetry {
    static func perform<T>(_ work: () throws -> T) throws -> T {
        var attempt = 0
        while true {
            do {
                return try work()
            } catch {
                attempt += 1
                guard attempt < 5 else { throw error }
                Thread.sleep(forTimeInterval: 0.5 * Double(attempt))
            }
        }
    }
}
