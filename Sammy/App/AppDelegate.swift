import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// With the menu bar icon showing, closing the window leaves Sammy running there.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !AppPreference.showsMenuBarIconNow
    }
}
