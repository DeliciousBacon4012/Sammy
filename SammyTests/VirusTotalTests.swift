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
