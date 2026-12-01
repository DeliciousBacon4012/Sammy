import SwiftUI

/// Keys for Sammy's own preferences, set in its Settings window and kept between launches.
enum AppPreference {
    static let showsRecommendations = "list.showsRecommendations"
    static let showsNotes = "list.showsNotes"
    static let showsTags = "list.showsTags"
    static let readsWhenActive = "list.readsWhenActive"
    static let dockBadge = "dock.countsRestartQueue"
    static let settingsTab = "settings.tab"
    static let showsMenuBarIcon = "menuBar.showsIcon"
    static let menuBarAlerts = "menuBar.showsAlertBadge"

    /// Whether Sammy's icon is in the menu bar. On unless turned off.
    static var showsMenuBarIconNow: Bool {
        UserDefaults.standard.object(forKey: showsMenuBarIcon) as? Bool ?? true
    }
}

/// What each settings row shows besides its title, rating, and control.
struct RowDisplay: Equatable {
    var showsRecommendations = true
    var showsNotes = true
    var showsTags = true
}

extension EnvironmentValues {
    @Entry var rowDisplay = RowDisplay()
}
