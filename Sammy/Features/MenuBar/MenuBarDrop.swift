import AppKit
import OSLog

/// Files dropped on the menu bar icon go to Compress. SwiftUI's menu bar extra has no drop
/// API, so this takes AppKit's route for status items: register file URLs on the item's own
/// window and receive the drag as that window's delegate, which a window passes them to.
final class MenuBarDrop: NSObject, NSWindowDelegate, NSDraggingDestination {
    private let onDrop: ([URL]) -> Void
    private weak var window: NSWindow?

    init(onDrop: @escaping ([URL]) -> Void) {
        self.onDrop = onDrop
    }

    /// Whether the icon takes drops now. False while it's hidden.
    var isAttached: Bool { window?.isVisible == true && window?.delegate === self }

    /// Finds the icon's window and takes its drags. Call again after the icon comes back,
    /// since SwiftUI makes a new window each time. Leaves alone a window someone else
    /// already handles.
    func attach() {
        guard !isAttached,
              // A status bar has several such windows; the icon's is the one with its button.
              let window = NSApp.windows.first(where: { NSStringFromClass(type(of: $0)) == "NSStatusBarWindow" && $0.isVisible && Self.button(in: $0) != nil }),
              window.delegate == nil
        else { return }
        window.registerForDraggedTypes([.fileURL])
        window.delegate = self
        self.window = window
        Log.app.info("The menu bar icon takes dropped files")
    }

    func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard !files(in: sender).isEmpty else { return [] }
        button?.highlight(true)
        return .copy
    }

    func draggingExited(_ sender: (any NSDraggingInfo)?) {
        button?.highlight(false)
    }

    func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        button?.highlight(false)
        let files = files(in: sender)
        guard !files.isEmpty else { return false }
        onDrop(files)
        return true
    }

    /// The videos, pictures, and PDFs being dragged.
    private func files(in drag: any NSDraggingInfo) -> [URL] {
        let urls = drag.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { CompressModel.kind(of: $0) != nil }
    }

    private var button: NSButton? { window.flatMap(Self.button(in:)) }

    /// The icon's button, somewhere inside the window.
    private static func button(in window: NSWindow) -> NSButton? {
        func find(_ view: NSView) -> NSButton? {
            view as? NSButton ?? view.subviews.lazy.compactMap(find).first
        }
        return window.contentView.flatMap(find)
    }
}
