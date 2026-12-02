import Darwin
import Foundation

/// Each process's open network connections, from one `nettop` sample, and the names behind
/// the addresses. nettop sees every process's connections without a password, but only the
/// addresses and byte counts, never what's sent.
nonisolated enum NetworkTraffic {
    struct Connection: Hashable, Sendable {
        var pid: pid_t
        var process: String
        /// "tcp4", "udp6", and so on.
        var kind: String
        var local: String
        var address: String
        var port: Int
        /// Bytes so far, since the connection opened.
        var received: UInt64
        var sent: UInt64

        var key: String { "\(pid) \(kind) \(local) \(address) \(port)" }
    }

    /// One sample, every connection, with numeric addresses.
    static let arguments = ["-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"]

    /// Reads nettop's lines: a process ("Safari.512,1234,567,") followed by its connections
    /// ("tcp4 192.168.1.2:52345<->17.57.144.43:443,1200,500,").
    static func connections(fromNettop text: String) -> [Connection] {
        var connections: [Connection] = []
        var process: (pid: pid_t, name: String)?
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 3 else { continue }
            let first = fields[0]
            if let arrow = first.range(of: "<->") {
                let parts = first[..<arrow.lowerBound].split(separator: " ", maxSplits: 1)
                guard let process, parts.count == 2,
                      let remote = endpoint(first[arrow.upperBound...], isIPv6: parts[0].hasSuffix("6")) else { continue }
                connections.append(Connection(pid: process.pid, process: process.name, kind: String(parts[0]), local: String(parts[1]),
                                              address: remote.address, port: remote.port,
                                              received: UInt64(fields[1]) ?? 0, sent: UInt64(fields[2]) ?? 0))
            } else if let dot = first.lastIndex(of: "."), let pid = pid_t(first[first.index(after: dot)...]) {
                process = (pid, String(first[..<dot]))
            } else {
                process = nil
            }
        }
        return connections
    }

    /// "17.57.144.43:443", or for IPv6 "2606:4700::6810:84e5.443"; nil for a wildcard.
    static func endpoint(_ text: Substring, isIPv6: Bool) -> (address: String, port: Int)? {
        guard let split = text.lastIndex(of: isIPv6 ? "." : ":"),
              let port = Int(text[text.index(after: split)...]), port > 0 else { return nil }
        let address = text[..<split].split(separator: "%").first.map(String.init) ?? ""
        return address.isEmpty || address == "*" ? nil : (address, port)
    }

    /// Whether an address is out on the internet: not this Mac, the local network, or a
    /// multicast group.
    static func isInternet(_ address: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, address, &v4) == 1 {
            let bytes = withUnsafeBytes(of: v4.s_addr) { Array($0) }
            return isInternet(v4: bytes)
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, address, &v6) == 1 else { return false }
        let bytes = withUnsafeBytes(of: v6) { Array($0) }
        // An IPv4 address written as IPv6 (::ffff:a.b.c.d).
        if bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF { return isInternet(v4: Array(bytes[12...])) }
        if bytes.dropLast().allSatisfy({ $0 == 0 }) { return false } // :: and ::1
        if bytes[0] == 0xFF { return false }                          // multicast
        if bytes[0] == 0xFE, bytes[1] & 0xC0 == 0x80 { return false } // link-local
        if bytes[0] & 0xFE == 0xFC { return false }                   // unique local
        return true
    }

    private static func isInternet(v4 bytes: [UInt8]) -> Bool {
        switch (bytes[0], bytes[1]) {
        case (0, _), (10, _), (127, _), (169, 254), (192, 168): false
        case (172, let second) where (16...31).contains(second): false
        case (100, let second) where (64...127).contains(second): false
        case (let first, _) where first >= 224: false
        default: true
        }
    }

    /// The name an address's owner gives it, like "ec2-3-1-2-3.compute-1.amazonaws.com";
    /// nil when there's none. It can take seconds, so it runs on its own thread.
    static func name(of address: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: lookUpName(address))
            }
        }
    }

    private static func lookUpName(_ address: String) -> String? {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        var v4 = sockaddr_in()
        var v6 = sockaddr_in6()
        let status: Int32
        if inet_pton(AF_INET, address, &v4.sin_addr) == 1 {
            v4.sin_family = sa_family_t(AF_INET)
            v4.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            status = withUnsafePointer(to: &v4) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &host, socklen_t(host.count), nil, 0, NI_NAMEREQD)
                }
            }
        } else if inet_pton(AF_INET6, address, &v6.sin6_addr) == 1 {
            v6.sin6_family = sa_family_t(AF_INET6)
            v6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            status = withUnsafePointer(to: &v6) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in6>.size), &host, socklen_t(host.count), nil, 0, NI_NAMEREQD)
                }
            }
        } else {
            return nil
        }
        guard status == 0 else { return nil }
        let name = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self).lowercased()
        return name.isEmpty || name == address ? nil : name
    }

    /// The addresses a host name stands for now, on its own thread.
    static func addresses(of host: String) async -> [String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: lookUpAddresses(host))
            }
        }
    }

    private static func lookUpAddresses(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return [] }
        defer { freeaddrinfo(first) }
        var addresses: [String] = []
        for entry in sequence(first: first, next: { $0.pointee.ai_next }) {
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 {
                addresses.append(String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
            }
        }
        return addresses
    }

    /// The app a program belongs to (its outermost .app), or the program itself.
    static func owner(ofProgram path: String) -> String {
        // Safari and its helpers run from a cryptex, but the app is /Applications/Safari.app.
        var path = path
        for cryptex in ["/System/Volumes/Preboot/Cryptexes/App/System", "/System/Cryptexes/App/System"] where path.hasPrefix(cryptex + "/") {
            path = String(path.dropFirst(cryptex.count))
        }
        guard let range = path.range(of: ".app/") else { return path }
        return String(path[..<range.lowerBound]) + ".app"
    }

    /// The program a process runs, from the kernel.
    static func program(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }
}
