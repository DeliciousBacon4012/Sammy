import XCTest
@testable import Sammy

/// File fingerprints, the VirusTotal lookup with a fake connection, and the free key's
/// allowance. Nothing here goes to the network or the Keychain.
final class VirusTotalTests: XCTestCase {
    final class FakeFetcher: HTTPFetching, @unchecked Sendable {
        var status = 200
        var body = Data()
        private(set) var requests: [URLRequest] = []

        func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            requests.append(request)
            return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    func testHashes() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("abc-\(UUID().uuidString)")
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(FileHasher.hash(file), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(FileHasher.hash(file, .sha1), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(FileHasher.hash(file, .md5), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertNil(FileHasher.hash(file.appendingPathExtension("gone")))
    }

    func testLookup() async {
        let fetcher = FakeFetcher()
        let client = VirusTotalClient(fetcher: fetcher)
        let hash = String(repeating: "a", count: 64)
        fetcher.body = Data("""
        {"data": {"attributes": {"meaningful_name": "Installer.dmg", "last_analysis_stats": {"malicious": 3, "suspicious": 1, "undetected": 60, "harmless": 0, "timeout": 2}}}}
        """.utf8)
        let found = await client.lookup(sha256: hash, key: "KEY")
        XCTAssertEqual(found, .found(VirusTotalReport(malicious: 3, suspicious: 1, clean: 60, name: "Installer.dmg", sha256: hash)))
        XCTAssertEqual(fetcher.requests.first?.url?.absoluteString, "https://www.virustotal.com/api/v3/files/\(hash)")
        XCTAssertEqual(fetcher.requests.first?.value(forHTTPHeaderField: "x-apikey"), "KEY")
        XCTAssertEqual(fetcher.requests.first?.httpMethod, "GET", "A lookup never uploads")

        for (status, result) in [(404, VirusTotalResult.unknown), (429, .limited), (401, .badKey), (500, .failed)] {
            fetcher.status = status
            let answer = await client.lookup(sha256: hash, key: "KEY")
            XCTAssertEqual(answer, result)
        }
        let before = fetcher.requests.count
        let bad = await client.lookup(sha256: "not a hash", key: "KEY")
        XCTAssertEqual(bad, .failed)
        XCTAssertEqual(fetcher.requests.count, before, "Nothing is sent for something that isn't a SHA-256")
    }

    /// The model keeps the key, answers repeats at once, and waits once four went this minute.
    @MainActor
    func testModel() async {
        let suite = FileManager.default.temporaryDirectory.appendingPathComponent("vt-\(UUID().uuidString)").path
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let fetcher = FakeFetcher()
        fetcher.body = Data(#"{"data":{"attributes":{"last_analysis_stats":{"malicious":0,"undetected":70}}}}"#.utf8)
        let model = VirusTotalModel(client: VirusTotalClient(fetcher: fetcher), store: MemoryKeyStore(), defaults: defaults)
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        var pauses: [Duration] = []
        model.now = { start }
        model.pause = { pauses.append($0) }
        XCTAssertFalse(model.hasKey)
        XCTAssertFalse(model.saveKey("short"))
        XCTAssertTrue(model.saveKey(" " + String(repeating: "ab", count: 32) + "\n"))
        XCTAssertTrue(model.hasKey)

        for digit in 1...4 {
            let result = await model.check(sha256: String(repeating: "\(digit)", count: 64))
            XCTAssertEqual(result, .found(VirusTotalReport(malicious: 0, suspicious: 0, clean: 70, sha256: String(repeating: "\(digit)", count: 64))))
        }
        XCTAssertTrue(pauses.isEmpty)
        _ = await model.check(sha256: String(repeating: "1", count: 64))
        XCTAssertEqual(fetcher.requests.count, 4, "A repeat is answered from before")
        _ = await model.check(sha256: String(repeating: "5", count: 64))
        XCTAssertEqual(pauses, [.seconds(60)], "The fifth this minute waits")
        XCTAssertEqual((defaults.array(forKey: "virusTotal.lookupTimes") as? [Double])?.count, 5)

        model.removeKey()
        XCTAssertFalse(model.hasKey)
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vt-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// An app is checked by its main program; anything else by itself.
    func testChecksAnAppByItsProgram() throws {
        let app = try temporaryFolder().appendingPathComponent("Thing.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try (["CFBundleExecutable": "thing", "CFBundleIdentifier": "test.thing"] as NSDictionary).write(to: app.appendingPathComponent("Contents/Info.plist"))
        try Data("program".utf8).write(to: app.appendingPathComponent("Contents/MacOS/thing"))
        XCTAssertEqual(VirusTotalModel.program(for: app).lastPathComponent, "thing")
        let file = URL(fileURLWithPath: "/bin/ls")
        XCTAssertEqual(VirusTotalModel.program(for: file), file)
    }

    @MainActor
    func testCheckFileKeepsTheRowsAnswer() async throws {
        let folder = try temporaryFolder()
        let file = folder.appendingPathComponent("tool")
        try Data("hello".utf8).write(to: file)
        let fetcher = FakeFetcher()
        fetcher.status = 404
        let suite = folder.appendingPathComponent("defaults").path
        let model = VirusTotalModel(client: VirusTotalClient(fetcher: fetcher), store: MemoryKeyStore(String(repeating: "ab", count: 32)), defaults: UserDefaults(suiteName: suite)!)
        model.pause = { _ in }
        await model.checkFile(file)
        XCTAssertEqual(model.outcomes[file], .unknown)
        XCTAssertTrue(model.checking.isEmpty)
        XCTAssertEqual(fetcher.requests.first?.url?.lastPathComponent, "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824", "Only the SHA-256 is sent")

        await model.checkFile(folder.appendingPathComponent("missing"))
        XCTAssertTrue(model.unreadable.contains(folder.appendingPathComponent("missing")))
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    /// An upload goes as "sample" with the extension, never under the file's own name, and
    /// the next check asks VirusTotal again.
    @MainActor
    func testUploadSendsTheFileWithoutItsName() async throws {
        let folder = try temporaryFolder()
        let file = folder.appendingPathComponent("Jane's secret tool.sh")
        try Data("#!/bin/sh\necho hi\n".utf8).write(to: file)
        let fetcher = FakeFetcher()
        fetcher.status = 404
        let suite = folder.appendingPathComponent("defaults").path
        let model = VirusTotalModel(client: VirusTotalClient(fetcher: fetcher), store: MemoryKeyStore(String(repeating: "ab", count: 32)), defaults: UserDefaults(suiteName: suite)!)
        model.pause = { _ in }
        await model.checkFile(file)
        XCTAssertEqual(model.outcomes[file], .unknown)

        fetcher.status = 200
        let sent = await model.upload(file)
        XCTAssertEqual(sent, .sent)
        let request = try XCTUnwrap(fetcher.requests.last)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://www.virustotal.com/api/v3/files")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-apikey"), String(repeating: "ab", count: 32))
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("filename=\"sample.sh\""))
        XCTAssertTrue(body.contains("echo hi"))
        XCTAssertFalse(body.contains("Jane"))
        XCTAssertTrue(model.uploaded.contains(file))
        XCTAssertNil(model.outcomes[file])

        fetcher.body = Data(#"{"data":{"attributes":{"last_analysis_stats":{"malicious":1,"undetected":60}}}}"#.utf8)
        await model.checkFile(file)
        XCTAssertEqual(fetcher.requests.count, 3, "Asked again after the upload")
        if case .found(let report)? = model.outcomes[file] { XCTAssertEqual(report.flagged, 1) } else { XCTFail("\(String(describing: model.outcomes[file]))") }
        XCTAssertFalse(model.uploaded.contains(file))

        fetcher.status = 429
        let limited = await model.upload(file)
        XCTAssertEqual(limited, .limited)
        XCTAssertEqual(model.uploadFailures[file], .limited)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    func testUploadRefusesBigFiles() async throws {
        let file = try temporaryFolder().appendingPathComponent("big.bin")
        try Data(count: 2048).write(to: file)
        let fetcher = FakeFetcher()
        let result = await VirusTotalClient(fetcher: fetcher).upload(file, key: "k", maxSize: 1024)
        XCTAssertEqual(result, .tooBig)
        XCTAssertTrue(fetcher.requests.isEmpty)
    }

    func testAllowance() {
        let allowance = VirusTotalAllowance()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        XCTAssertEqual(allowance.nextSlot(after: [], now: now), now)
        let four = (0..<4).map { now.addingTimeInterval(-50 + Double($0) * 10) }
        XCTAssertEqual(allowance.nextSlot(after: four, now: now), four[0].addingTimeInterval(60), "Waits for the oldest of the last four to be a minute old")
        XCTAssertEqual(allowance.nextSlot(after: Array(four.dropFirst()), now: now), now)
        let day = (0..<500).map { now.addingTimeInterval(-Double($0) * 61) }.filter { Calendar.current.isDate($0, inSameDayAs: now) }
        if day.count == 500 { XCTAssertNil(allowance.nextSlot(after: day, now: now), "500 today is all") }
        XCTAssertNil(VirusTotalAllowance(perDay: 2).nextSlot(after: [now.addingTimeInterval(-120), now.addingTimeInterval(-90)], now: now))
    }
}
