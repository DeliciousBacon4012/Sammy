import AppKit
import SwiftUI

/// Sammy's menu bar icons, drawn from the owner's artwork in the asset catalog.
enum MenuBarIcon {
    /// The plain face, a template the menu bar colors for its light or dark look.
    static let plain: NSImage = {
        let image = NSImage(resource: .menuBar)
        image.isTemplate = true
        image.accessibilityDescription = String(localized: "Sammy")
        return image
    }()

    /// The face with the orange badge, for when changes wait.
    static let alert: NSImage = badged(NSImage(resource: .menuBarBadgeFace), with: NSImage(resource: .menuBarAlertBadge), description: String(localized: "Sammy, changes waiting"))

    /// A colored badge can't be part of a template, so the face is painted in the label color
    /// each time it's drawn. That follows the menu bar's look, which goes by the wallpaper
    /// rather than the app's appearance. Nonisolated, since AppKit may draw it off the main thread.
    nonisolated private static func badged(_ face: NSImage, with badge: NSImage, description: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // The layer keeps the tint to the face's own strokes.
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            face.draw(in: rect)
            NSColor.labelColor.set()
            rect.fill(using: .sourceAtop)
            context.endTransparencyLayer()
            badge.draw(in: rect)
            return true
        }
        image.isTemplate = false
        image.cacheMode = .never
        image.accessibilityDescription = description
        return image
    }
}

/// The icon in the menu bar, badged while changes wait. Its own view, so only it redraws when
/// they do.
struct MenuBarLabel: View {
    let model: SettingsModel
    let orphans: OrphansModel
    @AppStorage(AppPreference.menuBarAlerts) private var showsAlerts = true

    var body: some View {
        let waits = showsAlerts && (model.waitingCount > 0 || !orphans.newDepartures.isEmpty)
        Image(nsImage: waits ? MenuBarIcon.alert : MenuBarIcon.plain)
            .accessibilityLabel(waits ? Text("Sammy, changes waiting") : Text("Sammy"))
    }
}
