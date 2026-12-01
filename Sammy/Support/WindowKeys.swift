import AppKit
import Carbon.HIToolbox
import SwiftUI

extension View {
    /// Esc closes the window this view is in, as it closes a dialog. Text still being composed,
    /// and sheets, get Esc first.
    func closesOnEscape() -> some View {
        background(EscapeCloser())
    }
}

/// Watches the keys while its window is in front. SwiftUI's own exit command only reaches
/// views that have focus, and the welcome usually has none.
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
                  event.keyCode == UInt16(kVK_Escape),
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  window.attachedSheet == nil,
                  (window.firstResponder as? NSTextView)?.hasMarkedText() != true
            else { return event }
            window.performClose(nil)
            return nil
        }
    }

    isolated deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}
