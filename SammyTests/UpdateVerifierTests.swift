import CryptoKit
import XCTest
@testable import Sammy

/// The checks before an update is installed, with made-up apps and keys made here.
final class UpdateVerifierTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("UpdateVerifierTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    func testEdDSASignatureMustMatchTheAppsKey() throws {
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        let file = base.appendingPathComponent("App.zip")
        let data = Data("the update".utf8)
        try data.write(to: file)
        let signature = try key.signature(for: data).base64EncodedString()

        XCTAssertNil(UpdateVerifier.checkEdDSA(file: file, signature: signature, publicKey: publicKey))
        XCTAssertNil(UpdateVerifier.checkEdDSA(file: file, signature: nil, publicKey: nil))
        XCTAssertEqual(UpdateVerifier.checkEdDSA(file: file, signature: nil, publicKey: publicKey), .missingEdDSASignature)
        let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        XCTAssertEqual(UpdateVerifier.checkEdDSA(file: file, signature: signature, publicKey: other), .badEdDSASignature)
        try Data("changed".utf8).write(to: file)
        XCTAssertEqual(UpdateVerifier.checkEdDSA(file: file, signature: signature, publicKey: publicKey), .badEdDSASignature)
    }

    func testUpdateMustComeFromTheSameDeveloperAndBeNotarized() {
        let installed = UpdateFacts(bundleID: "com.example.App", version: "100", teamID: "ABCDE12345", isIntact: true, isNotarized: true)
        let good = UpdateFacts(bundleID: "com.example.App", version: "110", teamID: "ABCDE12345", isIntact: true, isNotarized: true)
        XCTAssertEqual(UpdateVerifier.problems(new: good, installed: installed), [])

        var other = good
        other.teamID = "ZZZZZ99999"
        XCTAssertEqual(UpdateVerifier.problems(new: other, installed: installed), [.differentDeveloper])
        other.teamID = nil
        XCTAssertEqual(UpdateVerifier.problems(new: other, installed: installed), [.differentDeveloper])

        var broken = good
        broken.isIntact = false
        broken.isNotarized = false
        XCTAssertEqual(UpdateVerifier.problems(new: broken, installed: installed), [.notIntact, .notNotarized])

        var older = good
        older.version = "90"
        older.bundleID = "com.example.Other"
        XCTAssertEqual(UpdateVerifier.problems(new: older, installed: installed), [.differentApp, .notNewer])
    }

    private func makeApp(_ name: String, in folder: URL) throws -> URL {
        let app = folder.appendingPathComponent("\(name).app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "com.example.\(name)", "CFBundleVersion": "2"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    func testUnpacksAZipAndFindsTheApp() async throws {
        let source = base.appendingPathComponent("Source")
        let app = try makeApp("Alpha", in: source)
        let runner = ProcessRunner(timeout: .seconds(30))
        let zip = base.appendingPathComponent("Alpha-2.zip")
        let made = await runner.run(.ditto, ["-c", "-k", "--keepParent", app.path, zip.path])
        XCTAssertEqual(made?.status, 0)

        let found = await UpdateVerifier.unpack(zip, into: base.appendingPathComponent("Unpacked"), appName: "Alpha", commands: runner)
        XCTAssertEqual(found?.lastPathComponent, "Alpha.app")
        let facts = try UpdateFacts.read(XCTUnwrap(found))
        XCTAssertEqual(facts.bundleID, "com.example.Alpha")
        XCTAssertEqual(facts.version, "2")
        // An unsigned app never passes.
        XCTAssertFalse(facts.isIntact)
        XCTAssertNil(facts.teamID)

        let unknown = base.appendingPathComponent("Alpha.tar.gz")
        try Data().write(to: unknown)
        let none = await UpdateVerifier.unpack(unknown, into: base.appendingPathComponent("Other"), appName: "Alpha", commands: runner)
        XCTAssertNil(none)
    }
}
