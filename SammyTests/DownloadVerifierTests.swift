import XCTest
@testable import Sammy

/// Verify Download's checks: pasted fingerprints, one-pass hashing, and signatures.
final class DownloadVerifierTests: XCTestCase {
    private let sha256 = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
    private let sha1 = "aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d"
    private let md5 = "5d41402abc4b2a76b9719d911017c592"

    private func file(_ text: String, named name: String = "hello.txt") throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("verify-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func testHashesAllThreeInOneRead() throws {
        let url = try file("hello")
        let hashes = try XCTUnwrap(FileHasher.hashes(url))
        XCTAssertEqual(hashes, [.sha256: sha256, .sha1: sha1, .md5: md5])
        for algorithm in FileHasher.Algorithm.allCases {
            XCTAssertEqual(FileHasher.hash(url, algorithm), hashes[algorithm])
        }
        XCTAssertNil(FileHasher.hashes(url.appendingPathExtension("missing")))
    }

    func testFindsTheHashInWhatWasPasted() {
        XCTAssertEqual(DownloadVerifier.normalize("  \(sha256.uppercased())\n"), sha256)
        XCTAssertEqual(DownloadVerifier.normalize("SHA256: \(sha256)"), sha256)
        XCTAssertEqual(DownloadVerifier.normalize("SHA-256 = \(sha256)"), sha256)
        XCTAssertEqual(DownloadVerifier.normalize("\(sha256)  Thing-1.2.dmg"), sha256)
        XCTAssertEqual(DownloadVerifier.normalize("SHA256 (Thing.dmg) = \(sha256)"), sha256)
    }

    func testComparesByTheHashsLength() {
        let hashes: [FileHasher.Algorithm: String] = [.sha256: sha256, .sha1: sha1, .md5: md5]
        XCTAssertEqual(DownloadVerifier.compare(sha256, with: hashes), .matches(.sha256))
        XCTAssertEqual(DownloadVerifier.compare(sha1.uppercased(), with: hashes), .matches(.sha1))
        XCTAssertEqual(DownloadVerifier.compare("md5: \(md5)", with: hashes), .matches(.md5))
        XCTAssertEqual(DownloadVerifier.compare(String(repeating: "0", count: 64), with: hashes), .differs(.sha256))
        XCTAssertEqual(DownloadVerifier.compare("hello", with: hashes), .notAHash)
        XCTAssertEqual(DownloadVerifier.compare(String(sha256.dropLast()), with: hashes), .notAHash)
        XCTAssertEqual(DownloadVerifier.compare("   ", with: hashes), .empty)
    }

    func testReadsPackageSignatures() {
        let developer = DownloadVerifier.packageSignature("""
        Package "Thing.pkg":
           Status: signed by a developer certificate issued by Apple for distribution
           Notarization: trusted by the Apple notary service
           Signed with a trusted timestamp on: 2026-01-01 10:00:00 +0000
           Certificate Chain:
            1. Developer ID Installer: Example Maker Inc (ABCDE12345)
               Expires: 2030-01-01 00:00:00 +0000
            2. Developer ID Certification Authority
        """)
        XCTAssertEqual(developer, DownloadSignature(kind: .package, developer: "Example Maker Inc", teamID: "ABCDE12345", notarized: true))

        let notNotarized = DownloadVerifier.packageSignature("""
           Status: signed by a developer certificate issued by Apple for distribution
           Certificate Chain:
            1. Developer ID Installer: Someone (ZZZ9999999)
        """)
        XCTAssertEqual(notNotarized.notarized, false)
        XCTAssertEqual(notNotarized.developer, "Someone")

        let apple = DownloadVerifier.packageSignature("""
           Status: signed Apple Software
           Certificate Chain:
            1. Software Update
        """)
        XCTAssertTrue(apple.isApple)
        XCTAssertNil(apple.developer)
        XCTAssertEqual(apple.notarized, true)

        let unsigned = DownloadVerifier.packageSignature("Package \"x.pkg\":\n   Status: no signature\n")
        XCTAssertFalse(unsigned.isSigned)
        XCTAssertNil(unsigned.notarized)
    }

    func testSignatureByKindOfFile() async throws {
        let package = try file("not really a package", named: "Thing.pkg")
        let commands = FakeCommands()
        commands.set(.pkgutil, ["--check-signature", package.path], "   Status: no signature\n")
        let read = await DownloadVerifier.signature(of: package, commands: commands)
        XCTAssertEqual(read, DownloadSignature(kind: .package))
        XCTAssertEqual(commands.runs, [["--check-signature", package.path]])

        let zip = await DownloadVerifier.signature(of: try file("zip", named: "Thing.zip"), commands: commands)
        XCTAssertEqual(zip.kind, .archive)
        let text = await DownloadVerifier.signature(of: try file("text"), commands: commands)
        XCTAssertEqual(text.kind, .other)

        let tool = await DownloadVerifier.signature(of: URL(fileURLWithPath: "/bin/ls"), commands: commands)
        XCTAssertEqual(tool.kind, .code)
        XCTAssertTrue(tool.isApple)
        XCTAssertEqual(tool.notarized, true)
    }

    @MainActor
    func testModelReadsAFileAndComparesWhatWasPasted() async throws {
        let model = VerifyModel(commands: FakeCommands())
        model.pasted = "SHA256: \(sha256)"
        model.open(try file("hello"))
        XCTAssertTrue(model.isReading)
        await model.waitUntilRead()
        XCTAssertFalse(model.isReading)
        XCTAssertEqual(model.size, 5)
        XCTAssertEqual(model.hashes?[.md5], md5)
        XCTAssertEqual(model.comparison, .matches(.sha256))
        XCTAssertEqual(model.signature?.kind, .other)
        model.pasted = sha1.replacingOccurrences(of: "a", with: "b")
        XCTAssertEqual(model.comparison, .differs(.sha1))

        // An app is a folder: no fingerprints, only a signature.
        let app = try file("x").deletingLastPathComponent().appendingPathComponent("Thing.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        model.open(app)
        await model.waitUntilRead()
        XCTAssertTrue(model.isFolder)
        XCTAssertFalse(model.unreadable)
        XCTAssertNil(model.hashes)
        XCTAssertEqual(model.comparison, .empty)
        XCTAssertEqual(model.signature?.kind, .code)
        XCTAssertFalse(model.signature?.isSigned ?? true)

        model.clear()
        XCTAssertNil(model.file)
        XCTAssertEqual(model.pasted, "")
    }
}
