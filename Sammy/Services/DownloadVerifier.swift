import Foundation

/// Who vouches for a downloaded file, as macOS would see it when it's opened.
nonisolated struct DownloadSignature: Equatable, Sendable {
    nonisolated enum Kind: Equatable, Sendable {
        /// An app, a disk image, or a program, checked with its code signature.
        case code
        /// An installer package, checked with `pkgutil`.
        case package
        /// A zip or other archive: nothing in it is checked until it's opened.
        case archive
        /// A document or other file that carries no signature.
        case other
    }

    var kind: Kind
    var isApple = false
    /// "Developer ID Application: Name (TEAM)" without the prefix, when it's signed.
    var developer: String?
    var teamID: String?
    /// Whether Apple notarized it; nil when that can't be told, or doesn't apply.
    var notarized: Bool?

    var isSigned: Bool { isApple || developer != nil || teamID != nil }
}

/// The checks behind Files › Verify Download, all done on this Mac: a pasted fingerprint
/// against the file's own, and its signature and notarization.
nonisolated enum DownloadVerifier {
    nonisolated enum Comparison: Equatable, Sendable {
        case empty
        /// Not 32, 40, or 64 hex digits.
        case notAHash
        case matches(FileHasher.Algorithm)
        case differs(FileHasher.Algorithm)
    }

    /// The hash in what was pasted: a bare hash, one with a "sha256:" or "SHA-256 =" label,
    /// or a checksum line like "hash  file.dmg".
    static func normalize(_ pasted: String) -> String {
        let words = pasted.lowercased()
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":=()")))
            .filter { !$0.isEmpty }
        let hashes = words.filter { word in FileHasher.Algorithm.allCases.contains { $0.length == word.count } && word.allSatisfy(\.isHexDigit) }
        return hashes.first ?? words.joined()
    }

    /// Which fingerprint the pasted one is, by its length, and whether the file has it.
    static func compare(_ pasted: String, with hashes: [FileHasher.Algorithm: String]) -> Comparison {
        let hash = normalize(pasted)
        guard !hash.isEmpty else { return .empty }
        guard hash.allSatisfy(\.isHexDigit), let algorithm = FileHasher.Algorithm.allCases.first(where: { $0.length == hash.count }) else {
            return .notAHash
        }
        return hashes[algorithm] == hash ? .matches(algorithm) : .differs(algorithm)
    }

    static func kind(of url: URL) -> DownloadSignature.Kind {
        switch url.pathExtension.lowercased() {
        case "pkg", "mpkg": return .package
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar": return .archive
        case "app", "dmg", "dylib", "framework", "bundle", "kext", "plugin", "appex": return .code
        default:
            // A program without an extension, like a command-line tool.
            return FileManager.default.isExecutableFile(atPath: url.path) ? .code : .other
        }
    }

    /// Reads the signature the way macOS would check it when the file is opened.
    static func signature(of url: URL, commands: any CommandRunning) async -> DownloadSignature {
        let kind = kind(of: url)
        switch kind {
        case .package:
            guard let output = await commands.run(.pkgutil, ["--check-signature", url.path]) else { return DownloadSignature(kind: kind) }
            return packageSignature(output.text)
        case .code:
            let signer = CodeSigner.read(url)
            let notarized = signer.isSigned && !signer.isApple ? Notarization.check(url) : (signer.isApple ? true : nil)
            return DownloadSignature(kind: kind, isApple: signer.isApple, developer: signer.developer, teamID: signer.teamID, notarized: notarized)
        case .archive, .other:
            return DownloadSignature(kind: kind)
        }
    }

    /// `pkgutil --check-signature`: the status, the notary line, and the first certificate.
    static func packageSignature(_ text: String) -> DownloadSignature {
        var signature = DownloadSignature(kind: .package)
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let status = lines.first { $0.hasPrefix("Status:") } ?? ""
        guard !status.contains("no signature"), !status.isEmpty else { return signature }
        signature.isApple = status.contains("signed Apple Software")
        if let notary = lines.first(where: { $0.hasPrefix("Notarization:") }) {
            signature.notarized = notary.contains("trusted by the Apple notary service")
        } else if signature.isApple {
            signature.notarized = true
        } else {
            signature.notarized = false
        }
        // "1. Developer ID Installer: Name (TEAMID)"
        if let first = lines.first(where: { $0.hasPrefix("1. ") }) {
            var name = String(first.dropFirst(3))
            for prefix in ["Developer ID Installer: ", "3rd Party Mac Developer Installer: ", "Apple Distribution: "] where name.hasPrefix(prefix) {
                name = String(name.dropFirst(prefix.count))
            }
            if let open = name.lastIndex(of: "("), name.hasSuffix(")") {
                signature.teamID = String(name[name.index(after: open)..<name.index(before: name.endIndex)])
                name = String(name[..<open]).trimmingCharacters(in: .whitespaces)
            }
            if !signature.isApple { signature.developer = name }
        }
        return signature
    }
}
