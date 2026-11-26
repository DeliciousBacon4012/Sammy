import Foundation
import IOKit

/// What any app can read about this Mac without asking: the model, the serial number, the
/// hardware UUID, and the user's names. The serial and UUID are built in; faking them would
/// mean turning off boot security, so Sammy only shows them.
nonisolated struct MacIdentity: Equatable, Sendable {
    /// "MacBook Pro (14-inch, 2023)"; Intel Macs don't say.
    var modelName: String?
    /// "Mac14,5".
    var modelIdentifier: String?
    var serialNumber: String?
    var hardwareUUID: String?
    var fullName: String
    var accountName: String

    /// Reads the I/O Registry, as any app can. Takes a few milliseconds.
    static func read() -> MacIdentity {
        let platform = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        defer {
            if platform != 0 { IOObjectRelease(platform) }
            if product != 0 { IOObjectRelease(product) }
        }
        return MacIdentity(
            modelName: text(property(product, "product-name")),
            modelIdentifier: text(property(platform, "model")),
            serialNumber: text(property(platform, kIOPlatformSerialNumberKey)),
            hardwareUUID: text(property(platform, kIOPlatformUUIDKey)),
            fullName: NSFullUserName(),
            accountName: NSUserName()
        )
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        guard entry != 0 else { return nil }
        return IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// A registry string, or bytes holding a C string as the device tree keeps them.
    static func text(_ value: Any?) -> String? {
        let string: String? = switch value {
        case let string as String: string
        case let data as Data: String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
        default: nil
        }
        return string.flatMap { $0.isEmpty ? nil : $0 }
    }
}
