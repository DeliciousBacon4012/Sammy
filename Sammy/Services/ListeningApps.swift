import Darwin
import Foundation
import Security

/// A program waiting for connections on a TCP port.
nonisolated struct ListeningSocket: Hashable, Sendable {
    let address: String
    let port: Int
    let pid: Int32

    /// Only programs on this Mac can connect to a loopback address.
    var isLocalOnly: Bool {
        address.hasPrefix("127.") || address == "::1" || address.hasPrefix("::1%") || address.hasPrefix("fe80::1%lo")
    }
}

/// Who signed a program: a developer and team, Apple, or no one.
nonisolated struct CodeSigner: Hashable, Sendable {
    var developer: String?
    var teamID: String?
    var isApple = false
    /// Signed with no certificate: the signature names no one.
    var isAdHoc = false

    var isSigned: Bool { isApple || developer != nil || teamID != nil }

    static func read(_ url: URL) -> CodeSigner {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return CodeSigner() }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any] else { return CodeSigner() }
        var signer = CodeSigner(teamID: info[kSecCodeInfoTeamIdentifier as String] as? String)
        signer.isApple = info[kSecCodeInfoPlatformIdentifier as String] != nil
        // kSecCodeSignatureAdhoc
        signer.isAdHoc = ((info[kSecCodeInfoFlags as String] as? UInt32) ?? 0) & 0x2 != 0
        if let leaf = (info[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first,
           let summary = SecCertificateCopySubjectSummary(leaf) as String? {
            signer.developer = developerName(fromCertificate: summary)
        }
        if signer.developer?.hasPrefix("Apple") == true, signer.teamID == nil { signer.isApple = true }
        return signer
    }

    /// "Developer ID Application: Jane Doe (ABCDE12345)" → "Jane Doe".
    static func developerName(fromCertificate summary: String) -> String? {
        var name = summary
        if let colon = name.firstIndex(of: ":") { name = String(name[name.index(after: colon)...]) }
        if let paren = name.lastIndex(of: "("), name.hasSuffix(")") { name = String(name[..<paren]) }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }
}

/// One program and the ports it listens on.
nonisolated struct ListeningApp: Identifiable, Hashable, Sendable {
    let pid: Int32
    let path: String
    let sockets: [ListeningSocket]
    let signer: CodeSigner
    var id: Int32 { pid }

    /// Anyone on the network could try to connect.
    var isReachable: Bool { sockets.contains { !$0.isLocalOnly } }

    /// The outermost app, or the program's own name.
    var name: String { MicrophoneUser(pid: pid, path: path).appName }
}

/// Reads every TCP port that's waiting for connections, and who signed each program. `lsof` sees
/// the user's own programs from any app. `netstat` also sees root's, but macOS hides network
/// sockets from it when an ad-hoc signed app runs it, so its lines are added when it has them.
nonisolated struct ListeningAppsReader: Sendable {
    let commands: any CommandRunning

    func read() async -> [ListeningApp]? {
        async let lsof = commands.run(.lsof, ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpn"])
        async let netstat = commands.run(.netstat, ["-anv"])
        let (owned, all) = await (lsof, netstat)
        // lsof exits 1 when nothing is listening, so only a missing answer from both fails.
        guard owned != nil || all != nil else { return nil }
        let sockets = Self.sockets(fromLsof: owned?.text ?? "") + Self.sockets(fromNetstat: all?.text ?? "")
        let byPID = Dictionary(grouping: sockets, by: \.pid)
        return byPID.compactMap { pid, sockets in
            guard let path = Self.path(of: pid) else { return nil }
            let unique = Array(Set(sockets)).sorted { ($0.port, $0.address) < ($1.port, $1.address) }
            return ListeningApp(pid: pid, path: path, sockets: unique, signer: CodeSigner.read(URL(fileURLWithPath: path)))
        }
        .sorted { ($0.isReachable ? 0 : 1, $0.name.localizedLowercase) < ($1.isReachable ? 0 : 1, $1.name.localizedLowercase) }
    }

    /// `lsof -F pn` prints "p<pid>", then "n<address>:<port>" for each socket; IPv6 addresses
    /// come in brackets.
    static func sockets(fromLsof text: String) -> [ListeningSocket] {
        var pid: Int32?
        return text.split(separator: "\n").compactMap { line in
            switch line.first {
            case "p":
                pid = Int32(line.dropFirst())
                return nil
            case "n":
                guard let pid, let colon = line.lastIndex(of: ":"), let port = Int(line[line.index(after: colon)...]) else { return nil }
                var address = String(line[line.index(after: line.startIndex)..<colon])
                if address.hasPrefix("["), address.hasSuffix("]") { address = String(address.dropFirst().dropLast()) }
                return ListeningSocket(address: address, port: port, pid: pid)
            default:
                return nil
            }
        }
    }

    /// The LISTEN lines: the local address and port, and the pid at the end of "process:pid".
    static func sockets(fromNetstat text: String) -> [ListeningSocket] {
        text.split(separator: "\n").compactMap { line in
            let columns = line.split(separator: " ", omittingEmptySubsequences: true)
            guard columns.count > 6, columns[0].hasPrefix("tcp"), columns[5] == "LISTEN",
                  let dot = columns[3].lastIndex(of: "."), let port = Int(columns[3][columns[3].index(after: dot)...]),
                  let owner = columns.dropFirst(6).first(where: { $0.contains(":") }),
                  let colon = owner.lastIndex(of: ":"), let pid = Int32(owner[owner.index(after: colon)...]) else { return nil }
            return ListeningSocket(address: String(columns[3][..<dot]), port: port, pid: pid)
        }
    }

    private static func path(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
