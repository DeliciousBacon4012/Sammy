import Foundation

/// Where a copy made from a file goes: beside the original, or Downloads when that folder can't
/// be written to, like a disk image, a read-only share, or another account's folder.
nonisolated enum OutputFolder {
    static func folder(for source: URL) -> URL {
        let folder = source.deletingLastPathComponent()
        return FileManager.default.isWritableFile(atPath: folder.path) ? folder : URL.downloadsDirectory
    }

    /// Said under a finished copy that went to Downloads instead of beside its original.
    static func note(for output: URL, source: URL) -> String? {
        let beside = source.deletingLastPathComponent().standardizedFileURL.path
        return output.deletingLastPathComponent().standardizedFileURL.path == beside ? nil : String(localized: "Saved in Downloads; its own folder is read-only")
    }

    /// The real reason something failed, for the row under the file, without the path.
    static func reason(_ error: any Error) -> String {
        let error = error as NSError
        let text = error.localizedFailureReason ?? error.localizedDescription
        return text.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}
