import CYARA
import Foundation

/// Rules compiled by the YARA engine bundled in Sammy (Vendor/YARA). Compiling XProtect's
/// rules takes about a tenth of a second; one compiled set can then scan files from several
/// threads at once, which YARA allows.
nonisolated final class YARARules: @unchecked Sendable {
    /// One file of rules and the namespace its rules go in, so two files may reuse a name.
    nonisolated struct Source: Sendable {
        var namespace: String
        var text: String
    }

    /// A rule that matched: its name and the description Apple gives it, like "MACOS.ADLOAD".
    nonisolated struct Match: Hashable, Sendable, Codable {
        var rule: String
        var name: String?

        /// The description without the platform, like "ADLOAD", or the rule's name.
        var title: String {
            guard let name else { return rule }
            for prefix in ["MACOS.", "OSX."] where name.hasPrefix(prefix) {
                return String(name.dropFirst(prefix.count))
            }
            return name
        }
    }

    nonisolated enum Outcome: Equatable, Sendable {
        case scanned([Match])
        /// The file couldn't be opened or read.
        case unreadable
        case timedOut
        case failed(Int32)
    }

    nonisolated struct CompileError: Error, Equatable {
        var messages: [String]
    }

    /// Rules that report a match; private rules only help other rules.
    let count: Int
    private let rules: UnsafeMutablePointer<YR_RULES>

    private static let isReady = yr_initialize() == ERROR_SUCCESS

    /// Compiles the sources in order. Rules can't include other files.
    init(sources: [Source]) throws(CompileError) {
        guard Self.isReady else { throw CompileError(messages: ["YARA couldn't start."]) }
        var made: UnsafeMutablePointer<YR_COMPILER>?
        guard yr_compiler_create(&made) == ERROR_SUCCESS, let compiler = made else {
            throw CompileError(messages: ["YARA couldn't start."])
        }
        defer { yr_compiler_destroy(compiler) }
        let messages = Messages()
        var errors: Int32 = 0
        withExtendedLifetime(messages) {
            yr_compiler_set_callback(compiler, { level, _, line, _, message, context in
                guard level == YARA_ERROR_LEVEL_ERROR, let message, let context else { return }
                Unmanaged<Messages>.fromOpaque(context).takeUnretainedValue()
                    .list.append("Line \(line): \(String(cString: message))")
            }, Unmanaged.passUnretained(messages).toOpaque())
            yr_compiler_set_include_callback(compiler, nil, nil, nil)
            for source in sources where errors == 0 {
                errors += yr_compiler_add_string(compiler, source.text, source.namespace)
            }
        }
        guard errors == 0 else { throw CompileError(messages: messages.list) }
        var compiled: UnsafeMutablePointer<YR_RULES>?
        guard yr_compiler_get_rules(compiler, &compiled) == ERROR_SUCCESS, let compiled else {
            throw CompileError(messages: ["YARA ran out of memory."])
        }
        rules = compiled
        count = Int(sammy_yara_public_rule_count(compiled))
    }

    deinit {
        yr_rules_destroy(rules)
    }

    /// Checks one file, giving up after `timeout` seconds. Safe to call from any thread.
    func scan(_ url: URL, timeout: Int32 = 10) -> Outcome {
        let found = Found()
        let result = withExtendedLifetime(found) {
            url.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else { return ERROR_COULD_NOT_OPEN_FILE }
                return yr_rules_scan_file(rules, path, SCAN_FLAGS_FAST_MODE, { _, message, data, context in
                    if message == CALLBACK_MSG_RULE_MATCHING, let data, let context {
                        let rule = data.assumingMemoryBound(to: YR_RULE.self)
                        Unmanaged<Found>.fromOpaque(context).takeUnretainedValue().matches.append(Match(
                            rule: String(cString: sammy_yara_rule_identifier(rule)),
                            name: sammy_yara_rule_description(rule).map { String(cString: $0) }
                        ))
                    }
                    return CALLBACK_CONTINUE
                }, Unmanaged.passUnretained(found).toOpaque(), timeout)
            }
        }
        return switch result {
        case ERROR_SUCCESS: .scanned(found.matches)
        case ERROR_COULD_NOT_OPEN_FILE, ERROR_COULD_NOT_MAP_FILE: .unreadable
        case ERROR_SCAN_TIMEOUT: .timedOut
        default: .failed(result)
        }
    }

    /// Collects compile errors from YARA's callback.
    private nonisolated final class Messages {
        var list: [String] = []
    }

    /// Collects one scan's matches from YARA's callback.
    private nonisolated final class Found {
        var matches: [Match] = []
    }
}
