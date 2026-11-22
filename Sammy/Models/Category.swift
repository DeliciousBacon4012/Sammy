import Foundation

/// The categories of the settings list, in the order they're shown.
nonisolated enum Category: String, CaseIterable, Hashable, Sendable, Codable {
    case dock, windows, finder, menuBar, screenshots, keyboard, trackpad, sound
    case privacy, security, network, sharing
    case safari, textEdit, terminal, activityMonitor, otherApps, appleApps

    var title: String {
        switch self {
        case .dock: String(localized: "Dock")
        case .windows: String(localized: "Windows & Spaces")
        case .finder: String(localized: "Finder")
        case .menuBar: String(localized: "Menu Bar")
        case .screenshots: String(localized: "Screenshots")
        case .keyboard: String(localized: "Keyboard & Typing")
        case .trackpad: String(localized: "Trackpad")
        case .sound: String(localized: "Sound")
        case .privacy: String(localized: "Privacy")
        case .security: String(localized: "Security")
        case .network: String(localized: "Network")
        case .sharing: String(localized: "Sharing")
        case .safari: String(localized: "Safari")
        case .textEdit: String(localized: "TextEdit")
        case .terminal: String(localized: "Terminal")
        case .activityMonitor: String(localized: "Activity Monitor")
        case .otherApps: String(localized: "Other Apps")
        case .appleApps: String(localized: "Apple Apps")
        }
    }

    var symbol: String {
        switch self {
        case .dock: "dock.rectangle"
        case .windows: "macwindow.on.rectangle"
        case .finder: "folder"
        case .menuBar: "menubar.rectangle"
        case .screenshots: "camera.viewfinder"
        case .keyboard: "keyboard"
        case .trackpad: "rectangle.and.hand.point.up.left"
        case .sound: "speaker.wave.2"
        case .privacy: "hand.raised"
        case .security: "lock.shield"
        case .network: "network"
        case .sharing: "person.2"
        case .safari: "safari"
        case .textEdit: "doc.text"
        case .terminal: "terminal"
        case .activityMonitor: "chart.xyaxis.line"
        case .otherApps: "square.grid.2x2"
        case .appleApps: "trash"
        }
    }
}

/// The sidebar's groups of categories, the way System Settings groups its panes.
nonisolated enum CategoryGroup: String, CaseIterable, Identifiable, Hashable, Sendable {
    case desktop, input, privacySecurity, apps

    var id: String { rawValue }

    var title: String {
        switch self {
        case .desktop: String(localized: "Desktop")
        case .input: String(localized: "Input")
        case .privacySecurity: String(localized: "Privacy & Security")
        case .apps: String(localized: "Apps")
        }
    }

    var symbol: String {
        switch self {
        case .desktop: "menubar.dock.rectangle"
        case .input: "command"
        case .privacySecurity: "checkmark.shield"
        case .apps: "app"
        }
    }

    var categories: [Category] {
        Category.allCases.filter { $0.group == self }
    }
}

nonisolated extension Category {
    var group: CategoryGroup {
        switch self {
        case .dock, .windows, .finder, .menuBar, .screenshots: .desktop
        case .keyboard, .trackpad, .sound: .input
        case .privacy, .security, .network, .sharing: .privacySecurity
        case .safari, .textEdit, .terminal, .activityMonitor, .otherApps, .appleApps: .apps
        }
    }
}
