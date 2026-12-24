import CryptoKit
import Foundation
import Security

/// What's checked before an update replaces an installed app.
nonisolated struct UpdateFacts: Equatable, Sendable {
    var bundleID: String?
    var version: String?
    var teamID: String?
    /// The signature covers every file, nested code included, and nothing was changed.
    var isIntact = false
    var isNotarized = false

    /// Reads an app on disk.
    static func read(_ app: URL) -> UpdateFacts {
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        return UpdateFacts(
            bundleID: info?["CFBundleIdentifier"] as? String,
            version: info?["CFBundleVersion"] as? String,
            teamID: CodeSigner.read(app).teamID,
            isIntact: UpdateVerifier.isIntact(app),
            isNotarized: Notarization.check(app) == true
        )
    }
}

nonisolated enum UpdateProblem: Equatable, Sendable {
    case badEdDSASignature
    case missingEdDSASignature
    case notIntact
    case notNotarized
    case differentDeveloper
    case differentApp
    case notNewer
    case unknownVersion

    var message: String {
        switch self {
        case .badEdDSASignature: String(localized: "The download doesn't match the developer's update signature.")
        case .missingEdDSASignature: String(localized: "The update isn't signed with the key this app expects.")
        case .notIntact: String(localized: "The new version's code signature is broken or incomplete.")
        case .notNotarized: String(localized: "Apple hasn't notarized the new version.")
        case .differentDeveloper: String(localized: "The new version is signed by a different developer than the one installed.")
        case .differentApp: String(localized: "The download holds a different app.")
        case .notNewer: String(localized: "The download isn't newer than the installed version.")
        case .unknownVersion: String(localized: "The versions can't be compared, so the download may not be newer.")
        }
    }
}

/// The checks an update must pass before it's installed. Any problem stops it.
nonisolated enum UpdateVerifier {
    /// Compares the new app with the installed one.
    static func problems(new: UpdateFacts, installed: UpdateFacts) -> [UpdateProblem] {
        var problems: [UpdateProblem] = []
        if !new.isIntact { problems.append(.notIntact) }
        if !new.isNotarized { problems.append(.notNotarized) }
        if new.teamID == nil || new.teamID != installed.teamID { problems.append(.differentDeveloper) }
        if new.bundleID == nil || new.bundleID != installed.bundleID { problems.append(.differentApp) }
        if let version = new.version, let current = installed.version {
            if !Version.isNewer(version, than: current) { problems.append(.notNewer) }
        } else {
            problems.append(.unknownVersion)
        }
        return problems
    }

    /// Sparkle's EdDSA check: when the app has a public key, the download must carry a valid
    /// signature made with it. Apps without a key rely on the code signature checks alone.
    static func checkEdDSA(file: URL, signature: String?, publicKey: String?) -> UpdateProblem? {
        guard let publicKey else { return nil }
        guard let signature, let signatureData = Data(base64Encoded: signature) else { return .missingEdDSASignature }
        guard let keyData = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe),
              key.isValidSignature(signatureData, for: data)
        else { return .badEdDSASignature }
        return nil
    }

    /// Validates the whole signature, every nested framework and helper included, strictly.
    static func isIntact(_ app: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: UInt32(kSecCSCheckAllArchitectures) | UInt32(kSecCSStrictValidate) | UInt32(kSecCSCheckNestedCode))
        return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    }

    /// Unpacks a zip or opens a disk image and copies out the app named like the installed one
    /// (or the only app there) into `folder`. Nil when there's no app to find.
    static func unpack(_ download: URL, into folder: URL, appName: String, commands: any CommandRunning) async -> URL? {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        switch download.pathExtension.lowercased() {
        case "zip":
            guard let output = await commands.run(.ditto, ["-x", "-k", download.path, folder.path]), output.status == 0 else { return nil }
            return findApp(in: folder, named: appName)
        case "dmg":
            let mount = folder.appendingPathComponent("Volume")
            guard let output = await commands.run(.hdiutil, ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, download.path]), output.status == 0 else {
                // Stopped by its time limit, it may have opened the image anyway.
                _ = await commands.run(.hdiutil, ["detach", mount.path, "-force"])
                return nil
            }
            var copy: URL?
            if let found = findApp(in: mount, named: appName) {
                let target = folder.appendingPathComponent(found.lastPathComponent)
                if let output = await commands.run(.ditto, [found.path, target.path]), output.status == 0 { copy = target }
            }
            _ = await commands.run(.hdiutil, ["detach", mount.path, "-force"])
            return copy
        default:
            return nil
        }
    }

    /// The app with the installed app's name, or the only app, at the top of the folder.
    static func findApp(in folder: URL, named name: String) -> URL? {
        let apps = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "app" }
        return apps.first { $0.deletingPathExtension().lastPathComponent == name } ?? (apps.count == 1 ? apps[0] : nil)
    }
}
