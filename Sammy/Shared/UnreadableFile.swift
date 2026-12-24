import Foundation

/// A list an app keeps for itself that can't be read is renamed rather than started over in
/// place, so the next save can't replace the only copy of what was in it.
nonisolated enum UnreadableFile {
    /// Renames the file, such as "index.json" to "index (Unreadable 2026-12-24 at 11.58.40).json",
    /// and returns where it went. Nil when there's no file, or it couldn't be renamed.
    @discardableResult
    static func setAside(_ url: URL, now: Date = .now) -> URL? {
        // Only ever a file: anything else there isn't the app's to move.
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
        let stamp = now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) + " at "
            + now.formatted(Date.VerbatimFormatStyle(format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current))
        let name = "\(url.deletingPathExtension().lastPathComponent) (Unreadable \(stamp)).\(url.pathExtension)"
        let kept = url.deletingLastPathComponent().appendingPathComponent(name)
        do {
            try FileManager.default.moveItem(at: url, to: kept)
            return kept
        } catch {
            return nil
        }
    }
}
