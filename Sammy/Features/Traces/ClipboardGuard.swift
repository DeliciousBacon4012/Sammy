import AppKit
import Observation

/// How long a copied password may stay on the clipboard.
nonisolated enum PasswordClearing: Int, CaseIterable, Identifiable, Sendable {
    case never = 0
    case halfMinute = 30
    case minute = 60
    case fiveMinutes = 300

    var id: Self { self }

    var title: String {
        switch self {
        case .never: String(localized: "Never")
        case .halfMinute: String(localized: "After 30 Seconds")
        case .minute: String(localized: "After 1 Minute")
        case .fiveMinutes: String(localized: "After 5 Minutes")
        }
    }
}

/// Clears a password from the clipboard a while after it was copied. It goes by the mark password
/// managers put beside a password, and never reads what was copied. Anything copied since stays.
@Observable
final class ClipboardGuard {
    /// The clipboard as the guard sees it, so tests never touch the real one.
    struct Board {
        var changeCount: () -> Int
        var types: () -> [String]
        var clear: () -> Void

        static func general(clear: @escaping () -> Void) -> Board {
            Board(
                changeCount: { NSPasteboard.general.changeCount },
                types: { NSPasteboard.general.types?.map(\.rawValue) ?? [] },
                clear: clear
            )
        }
    }

    /// The mark most password managers and browsers use (nspasteboard.org), and 1Password's older one.
    static let marks: Set<String> = ["org.nspasteboard.ConcealedType", "com.agilebits.onepassword"]

    var delay: PasswordClearing {
        didSet {
            defaults.set(delay.rawValue, forKey: Self.key)
            waiting = nil
            seen = nil
            watch()
        }
    }

    @ObservationIgnored private let board: Board
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var seen: Int?
    /// The password waiting to be cleared: the clipboard's change count, and when it's due.
    @ObservationIgnored private var waiting: (change: Int, due: Date)?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var isStarted = false

    private static let key = "traces.clearsPasswords"

    init(board: Board, defaults: UserDefaults) {
        self.board = board
        self.defaults = defaults
        delay = PasswordClearing(rawValue: defaults.integer(forKey: Self.key)) ?? .never
    }

    func start() {
        isStarted = true
        watch()
    }

    /// Looks at the clipboard once: notes a new password, and clears one whose time is up.
    func check(now: Date = .now) {
        guard delay != .never else { return }
        let change = board.changeCount()
        if change != seen {
            seen = change
            waiting = Self.marks.isDisjoint(with: board.types()) ? nil : (change, now.addingTimeInterval(TimeInterval(delay.rawValue)))
        }
        guard let waiting, now >= waiting.due else { return }
        self.waiting = nil
        board.clear()
        seen = board.changeCount()
    }

    /// macOS doesn't announce copies, so the change count is compared every two seconds, only while
    /// this is on. The tolerance lets the Mac do it when it's awake anyway.
    private func watch() {
        task?.cancel()
        task = nil
        guard isStarted, delay != .never else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(for: .seconds(2), tolerance: .seconds(1))
            }
        }
    }
}
