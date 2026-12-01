import Foundation
import IOKit.ps

/// The names this Mac goes by: the one people see in AirDrop and Sharing, the one on the local
/// network (as name.local), and the Unix hostname when one is set.
nonisolated struct NetworkNames: Hashable, Sendable, Codable {
    var computer: String
    var local: String
    /// Nil when none is set, and macOS goes by the local name.
    var host: String?
}

nonisolated enum ComputerNames {
    /// What Macs are called out of the box when no one's name is in it.
    static let laptops = ["MacBook", "MacBook Air", "MacBook Pro"]
    static let desktops = ["iMac", "Mac mini", "Mac Studio", "Mac Pro"]

    /// A generic name for this kind of Mac, never the one it has.
    static func generic(isLaptop: Bool, avoiding current: String) -> String {
        var generator = SystemRandomNumberGenerator()
        return generic(isLaptop: isLaptop, avoiding: current, using: &generator)
    }

    static func generic(isLaptop: Bool, avoiding current: String, using generator: inout some RandomNumberGenerator) -> String {
        (isLaptop ? laptops : desktops).filter { $0 != current }.randomElement(using: &generator) ?? laptops[0]
    }

    static func isGeneric(_ name: String) -> Bool {
        (laptops + desktops + ["Mac"]).contains(name)
    }

    /// Whether a name gives away who owns the Mac, like "Jane's MacBook Pro", or holds part of
    /// the account's full name.
    static func includesOwner(_ name: String, fullName: String = NSFullUserName()) -> Bool {
        guard !isGeneric(name) else { return false }
        let lower = name.lowercased()
        if lower.contains("'s ") || lower.contains("’s ") { return true }
        return fullName.split(whereSeparator: { $0 == " " || $0 == "-" })
            .contains { $0.count >= 3 && lower.contains($0.lowercased()) }
    }

    /// Names that are safe to hand to `scutil` as root and that macOS accepts.
    static func isValid(_ names: NetworkNames) -> Bool {
        let computer = !names.computer.trimmingCharacters(in: .whitespaces).isEmpty && names.computer.count <= 63
            && names.computer.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
        return computer && isHostName(names.local) && (names.host.map(isHostName) ?? true)
    }

    /// Letters, digits, hyphens, and dots, as hostnames are.
    private static func isHostName(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 253 && !text.hasPrefix("-")
            && text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == ".") }
    }

    /// Whether this Mac runs on a battery of its own.
    static var isLaptop: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        return sources.contains { source in
            let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            return description?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }
}
