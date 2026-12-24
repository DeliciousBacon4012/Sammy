import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Esc and ⌘W for the app's own windows and panels. Each window catches them itself, so they
/// work whatever has focus inside it, and in panels that never make it the active app.
enum WindowKeys {
    /// True while a shortcut is being recorded, which needs Esc for itself. Set at launch by an app
    /// that records shortcuts.
    static var isRecordingShortcut: () -> Bool = { false }

    /// Esc with no modifier keys.
    nonisolated static func isEscape(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.keyCode == UInt16(kVK_Escape) && pressedModifiers(event).isEmpty
    }

    /// ⌘W, and nothing else held.
    nonisolated static func isCloseWindow(_ event: NSEvent) -> Bool {
        event.type == .keyDown && pressedModifiers(event) == .command
            && event.charactersIgnoringModifiers?.lowercased() == "w"
    }

    /// Text still being composed, such as Japanese before it's chosen, keeps Esc for itself, as
    /// does a shortcut being recorded. A text field that only has focus doesn't: Settings puts
    /// focus in its first field, and its fields save as they're typed in.
    static func leavesEscapeAlone(in window: NSWindow) -> Bool {
        (window.firstResponder as? NSTextView)?.hasMarkedText() == true
            || isRecordingShortcut() || window.attachedSheet != nil
    }

    nonisolated private static func pressedModifiers(_ event: NSEvent) -> NSEvent.ModifierFlags {
        event.modifierFlags.intersection([.command, .option, .control, .shift])
    }
}

extension View {
    /// Esc closes the window this view is in, as it closes a dialog. Text being typed and a
    /// shortcut being recorded get Esc first.
    func closesOnEscape() -> some View {
        background(EscapeCloser())
    }
}

/// Watches the keys while its window is in front. SwiftUI's own exit command only reaches
/// views that have focus, and a Settings pane or the welcome usually has none.
private struct EscapeCloser: NSViewRepresentable {
    func makeNSView(context: Context) -> EscapeCloserView { EscapeCloserView() }
    func updateNSView(_ nsView: EscapeCloserView, context: Context) {}
}

private final class EscapeCloserView: NSView {
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let window = self?.window, event.window === window, window.isKeyWindow,
                  WindowKeys.isEscape(event), !WindowKeys.leavesEscapeAlone(in: window)
            else { return event }
            window.performClose(nil)
            return nil
        }
    }

    isolated deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}
