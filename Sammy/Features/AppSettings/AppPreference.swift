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
    /// When a setup was last saved to a file, in seconds since the reference date; 0 is never.
    static let lastSavedSetup = "setUp.lastSaved"
    /// Large & Old Files: the smallest file listed, in bytes, and how many days make a file old.
    static let largeFileSize = "cleanUp.largeFileSize"
    static let oldFileAge = "cleanUp.oldFileAge"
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
