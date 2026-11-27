import CryptoKit
import Foundation

/// A file's fingerprint, read a megabyte at a time so large files don't fill memory.
nonisolated enum FileHasher {
    nonisolated enum Algorithm: String, CaseIterable, Sendable {
        case sha256, sha1, md5

        var title: String {
            switch self {
            case .sha256: "SHA-256"
            case .sha1: "SHA-1"
            case .md5: "MD5"
            }
        }

        /// How many hex digits its fingerprint has, which tells a pasted one's kind.
        var length: Int {
            switch self {
            case .sha256: 64
            case .sha1: 40
            case .md5: 32
            }
        }
    }

    /// All three in one read, as lowercase hex, or nil when the file can't be read.
    static func hashes(_ url: URL) -> [Algorithm: String]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var sha256 = SHA256(), sha1 = Insecure.SHA1(), md5 = Insecure.MD5()
        while true {
            let chunk: Data
            do { chunk = try handle.read(upToCount: 1 << 20) ?? Data() } catch { return nil }
            if chunk.isEmpty { break }
            sha256.update(data: chunk)
            sha1.update(data: chunk)
            md5.update(data: chunk)
        }
        func hex(_ digest: some Sequence<UInt8>) -> String { digest.map { String(format: "%02x", $0) }.joined() }
        return [.sha256: hex(sha256.finalize()), .sha1: hex(sha1.finalize()), .md5: hex(md5.finalize())]
    }

    /// Lowercase hex, or nil when the file can't be read.
    static func hash(_ url: URL, _ algorithm: Algorithm = .sha256) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var sha256 = SHA256(), sha1 = Insecure.SHA1(), md5 = Insecure.MD5()
        while true {
            // nil means the end of the file; a throw means it couldn't be read.
            let chunk: Data
            do { chunk = try handle.read(upToCount: 1 << 20) ?? Data() } catch { return nil }
            if chunk.isEmpty { break }
            switch algorithm {
            case .sha256: sha256.update(data: chunk)
            case .sha1: sha1.update(data: chunk)
            case .md5: md5.update(data: chunk)
            }
        }
        let digest: any Sequence<UInt8> = switch algorithm {
        case .sha256: sha256.finalize()
        case .sha1: sha1.finalize()
        case .md5: md5.finalize()
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
