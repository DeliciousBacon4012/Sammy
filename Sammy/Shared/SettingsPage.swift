import AppKit
import SwiftUI

/// The one size every pane shares. Larger text scrolls rather than growing the window.
enum SettingsLayout {
    static let width: CGFloat = 620
    static let height: CGFloat = 640
}

extension View {
    /// A Settings pane as System Settings lays one out: a grouped form with titled sections,
    /// switches on the trailing side, and notes in the section footers. Its buttons are Apple's
    /// glass ones. It scrolls when long.
    func settingsPage() -> some View {
        Form { self }
            .formStyle(.grouped)
            .buttonStyle(.glass)
            .frame(width: SettingsLayout.width, height: SettingsLayout.height)
            .background(OpensWithoutFocus())
    }
}

/// Settings opens at the top of the pane. Left alone, macOS puts focus in the pane's first
/// text field, which scrolls the form down to it. Tab and a click still reach every field.
private struct OpensWithoutFocus: NSViewRepresentable {
    func makeNSView(context: Context) -> FocusParkingView { FocusParkingView() }
    func updateNSView(_ nsView: FocusParkingView, context: Context) {}
}

private final class FocusParkingView: NSView {
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.initialFirstResponder = self
        // Switching panes: a field the old pane left in focus doesn't carry over.
        if window.isVisible, window.firstResponder is NSTextView {
            window.makeFirstResponder(self)
        }
    }
}

/// A section footer: a short explanation in secondary text, as System Settings writes them.
struct SettingsNote: View {
    let text: Text

    init(_ key: LocalizedStringKey) {
        text = Text(key)
    }

    init(verbatim string: String) {
        text = Text(verbatim: string)
    }

    var body: some View {
        text
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
