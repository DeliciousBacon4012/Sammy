import Carbon
import Foundation

/// A shortcut that works in every app while Sammy runs. Carbon's hot keys need no Accessibility
/// permission, unlike watching every key press.
nonisolated enum GlobalShortcutChoice: String, CaseIterable, Identifiable, Sendable {
    case none
    case controlOptionCommandL
    case controlOptionCommandK
    case controlOptionCommandPeriod

    var id: String { rawValue }

    /// "⌃⌥⌘L", or nil for none.
    var symbols: String? {
        switch self {
        case .none: nil
        case .controlOptionCommandL: "⌃⌥⌘L"
        case .controlOptionCommandK: "⌃⌥⌘K"
        case .controlOptionCommandPeriod: "⌃⌥⌘."
        }
    }

    /// The virtual key code and Carbon modifiers.
    var key: (code: UInt32, modifiers: UInt32)? {
        let modifiers = UInt32(controlKey | optionKey | cmdKey)
        return switch self {
        case .none: nil
        case .controlOptionCommandL: (UInt32(kVK_ANSI_L), modifiers)
        case .controlOptionCommandK: (UInt32(kVK_ANSI_K), modifiers)
        case .controlOptionCommandPeriod: (UInt32(kVK_ANSI_Period), modifiers)
        }
    }
}

/// Registers one shortcut and calls back when it's pressed.
protocol ShortcutRegistering: AnyObject {
    /// Returns false when macOS refuses, usually because another app has it.
    func register(_ choice: GlobalShortcutChoice, action: @escaping @MainActor () -> Void) -> Bool
}

final class CarbonShortcut: ShortcutRegistering {
    private var hotKey: EventHotKeyRef?
    private static var handler: EventHandlerRef?
    private static var action: (@MainActor () -> Void)?

    func register(_ choice: GlobalShortcutChoice, action: @escaping @MainActor () -> Void) -> Bool {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        Self.action = nil
        guard let key = choice.key else { return true }
        Self.installHandler()
        var ref: EventHotKeyRef?
        // "SAMY"
        let id = EventHotKeyID(signature: OSType(0x5341_4D59), id: 1)
        guard RegisterEventHotKey(key.code, key.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr else { return false }
        hotKey = ref
        Self.action = action
        return true
    }

    private static func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in CarbonShortcut.action?() }
            return noErr
        }, 1, &spec, nil, &handler)
    }
}
