import Foundation

/// Opens zip archives, disk images, and installer packages into a temporary folder for the
/// malware scan, so what's inside is checked too, then puts everything away. Disk images are
/// attached read-only and hidden from Finder. Nothing is ever agreed to or typed: encrypted
/// images are passed by, and an image that shows a license gets no answer and isn't opened.
/// Runs on the scan's own threads, so every step waits for its tool, up to a time limit.
nonisolated enum ArchiveOpener {
    enum Kind: Equatable, Sendable {
        case zip, diskImage, package
    }

    /// Why an archive wasn't opened.
    enum Failure: Error, Equatable {
        case tooBig
        case encrypted
        case couldNotOpen
    }

    /// Bigger archives aren't opened, so one huge download doesn't take the whole scan.
    static let maxSize = 512 << 20
    /// A zip that unpacks to more than this is passed by: a "zip bomb" is tiny but unpacks to
    /// terabytes.
    static let maxUnpacked: Int64 = 2 << 30
    static let timeout: TimeInterval = 120

    /// What kind of archive the file is, by its name; nil for anything else. Zip-based documents
    /// (Word, Pages, Java archives) aren't opened: they're checked as they are.
    static func kind(of url: URL) -> Kind? {
        switch url.pathExtension.lowercased() {
        case "zip": .zip
        case "dmg", "sparseimage": .diskImage
        case "pkg", "mpkg": .package
        default: nil
        }
    }

    /// Where archives are opened. Each gets its own folder, named after the running copy of Sammy.
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SammyArchives", isDirectory: true)

    /// Closes disk images and removes unpacked copies left by a Sammy that quit or crashed in the
    /// middle of a scan. What a running copy has open stays, and so does an image that won't close.
    static func putAwayLeftovers(in folder: URL = folder) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            if let owner = name.split(separator: "-").first.flatMap({ pid_t($0) }), kill(owner, 0) == 0 { continue }
            let left = folder.appendingPathComponent(name, isDirectory: true)
            let mount = left.appendingPathComponent("Volume", isDirectory: true).path
            if let volume = FolderListing.volume(of: mount), volume != FolderListing.volume(of: folder.path) {
                guard run("/usr/bin/hdiutil", ["detach", "-force", mount]) != nil else { continue }
            }
            try? FileManager.default.removeItem(at: left)
        }
    }

    /// Opens the archive, hands `look` the folder its contents are in, and always puts it away
    /// after. A flat package file opens; a package that's already a folder is walked as it is.
    static func open<T>(_ url: URL, kind: Kind, look: (URL) -> T) throws(Failure) -> T {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= maxSize else { throw .tooBig }
        let scratch = folder.appendingPathComponent("\(getpid())-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)) != nil else { throw .couldNotOpen }
        defer { try? FileManager.default.removeItem(at: scratch) }
        switch kind {
        case .zip:
            guard let listing = run("/usr/bin/zipinfo", ["-t", url.path]), let unpacked = unpackedSize(fromZipinfo: listing) else { throw .couldNotOpen }
            guard unpacked <= maxUnpacked else { throw .tooBig }
            let out = scratch.appendingPathComponent("Contents", isDirectory: true)
            guard run("/usr/bin/ditto", ["-x", "-k", "--noqtn", url.path, out.path]) != nil else { throw .couldNotOpen }
            return look(out)
        case .package:
            let out = scratch.appendingPathComponent("Contents", isDirectory: true)
            guard run("/usr/sbin/pkgutil", ["--expand-full", url.path, out.path]) != nil else { throw .couldNotOpen }
            return look(out)
        case .diskImage:
            if let answer = run("/usr/bin/hdiutil", ["isencrypted", url.path]), answer.contains("encrypted: YES") { throw .encrypted }
            let mount = scratch.appendingPathComponent("Volume", isDirectory: true)
            // Set first: an attach stopped by its time limit may have opened the image anyway.
            defer { _ = run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }
            guard run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen", "-noautofsck", "-noverify",
                                           "-mountpoint", mount.path, url.path]) != nil else { throw .couldNotOpen }
            return look(mount)
        }
    }

    /// The unpacked size zipinfo's summary line gives: "2 files, 166 bytes uncompressed, …".
    static func unpackedSize(fromZipinfo text: String) -> Int64? {
        guard let line = text.split(separator: "\n").last(where: { $0.contains("bytes uncompressed") }) else { return nil }
        let words = line.split(separator: " ")
        guard let index = words.firstIndex(of: "bytes"), index > 0 else { return nil }
        return Int64(words[index - 1])
    }

    /// Runs a tool with nothing on its input, so it can never wait for an answer, and returns
    /// what it printed, or nil when it failed or took too long. Output goes to a file, not a
    /// pipe: a helper the tool leaves running could hold a pipe open forever.
    private static func run(_ tool: String, _ arguments: [String]) -> String? {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("SammyArchives-\(UUID().uuidString).txt")
        guard FileManager.default.createFile(atPath: log.path, contents: nil), let output = try? FileHandle(forWritingTo: log) else { return nil }
        defer {
            try? output.close()
            try? FileManager.default.removeItem(at: log)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return nil
        }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            // Gone before anything is put away, so it can't open an image after that.
            if finished.wait(timeout: .now() + 5) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                finished.wait()
            }
            return nil
        }
        guard process.terminationStatus == 0, let data = try? Data(contentsOf: log) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
