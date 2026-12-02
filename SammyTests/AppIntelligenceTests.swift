import Foundation
import XCTest
@testable import Sammy

/// App Intelligence: reading Mach-O programs, and what a made-up app's files say it can do.
final class AppIntelligenceTests: XCTestCase {
    func testReadsASystemProgram() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "/bin/ls"), options: .alwaysMapped)
        let program = data.withUnsafeBytes { MachO.read($0) }
        XCTAssertTrue(program?.libraries.contains("/usr/lib/libSystem.B.dylib") ?? false)
        XCTAssertFalse(program?.text.isEmpty ?? true)
        XCTAssertNil(Data("not a program".utf8).withUnsafeBytes { MachO.read($0) })
    }

    func testReadsWhatAMadeUpAppCouldDo() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("AppIntelligence-\(UUID().uuidString)/Fake.app")
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Frameworks/Mixpanel.framework"), withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleExecutable": "Fake", "NSCameraUsageDescription": "For video calls.", "NSFooBarUsageDescription": "Because."]
        info.write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
        let strings = ["_IOPlatformSerialNumber", "_OBJC_CLASS_$_SentrySDK", "https://api.mixpanel.com/track",
                       "https://cdn.foo.co.uk/a", "http://example.com", "https://www.apple.com", "http://ns.example"]
        try Self.program(libraries: ["/usr/lib/libSystem.B.dylib", "@rpath/Sentry.framework/Versions/A/Sentry"], strings: strings)
            .write(to: app.appendingPathComponent("Contents/MacOS/Fake"))

        let report = AppIntelligence.read(app)
        XCTAssertEqual(report.kits, ["Mixpanel", "Sentry"])
        XCTAssertEqual(report.frameworks, ["Sentry"])
        XCTAssertEqual(report.capabilities, [AppIntelligence.Capability.serial.title])
        XCTAssertEqual(report.hosts, [.init(name: "api.mixpanel.com", isTracking: true), .init(name: "foo.co.uk", isTracking: false)])
        XCTAssertEqual(report.asks, [.init(permission: "Camera", reason: "For video calls."), .init(permission: "Foo bar", reason: "Because.")])
        XCTAssertEqual(report.entitlements, [])
        let summary = AppIntelligence.summary(report)
        XCTAssertTrue(summary.contains("serial number"), summary)
        XCTAssertTrue(summary.contains("Mixpanel and Sentry"), summary)
        XCTAssertTrue(summary.contains("an analytics or ad server"), summary)
        XCTAssertFalse(AppIntelligence.isTracking("docs.sentry.io"))
        XCTAssertTrue(AppIntelligence.isTracking("o1.ingest.sentry.io"))
        XCTAssertEqual(AppIntelligence.likelyFirst(["api-staging.anthropic.com", "api.anthropic.com", "github.com", "api.mixpanel.com"],
                                                   bundleID: "com.anthropic.claudefordesktop"),
                       ["api.mixpanel.com", "api.anthropic.com", "api-staging.anthropic.com", "github.com"])
    }

    func testPlainEntitlementsInWords() {
        let words = AppIntelligence.describe(entitlements: [
            "com.apple.security.device.camera": true,
            "com.apple.security.device.audio-input": true,
            "com.apple.security.device.microphone": true,
            "com.apple.security.network.client": false,
            "com.apple.security.cs.disable-library-validation": true,
        ])
        XCTAssertEqual(words, ["Load code signed by other developers", "Use the camera", "Use the microphone"])
    }

    /// A tiny 64-bit Mach-O whose symbol names are `strings`, linking `libraries`.
    static func program(libraries: [String], strings: [String]) -> Data {
        func le<T: FixedWidthInteger>(_ value: T) -> [UInt8] { withUnsafeBytes(of: value.littleEndian, Array.init) }
        var commands: [UInt8] = []
        let table: [UInt8] = strings.flatMap { Array($0.utf8) + [UInt8(0)] }
        var dylibs: [[UInt8]] = []
        for library in libraries {
            var name: [UInt8] = Array(library.utf8) + [UInt8(0)]
            while (24 + name.count) % 8 != 0 { name.append(0) }
            let fields: [UInt32] = [0xC, UInt32(24 + name.count), 24, 0, 0, 0]
            dylibs.append(fields.flatMap { le($0) } + name)
        }
        let size = 24 + dylibs.map(\.count).reduce(0, +)
        let stroff = UInt32(32 + size)
        let symtab: [UInt32] = [0x2, 24, 0, 0, stroff, UInt32(table.count)]
        commands += symtab.flatMap { le($0) }
        commands += dylibs.joined()
        let fields: [UInt32] = [0xFEED_FACF, 0x0100_000C, 0, 2, UInt32(1 + libraries.count), UInt32(size), 0, 0]
        let header = fields.flatMap { le($0) }
        return Data(header + commands + table)
    }
}
