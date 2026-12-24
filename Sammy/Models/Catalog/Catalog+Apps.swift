import Foundation

// Settings for Apple's apps, and removing the ones that can go.
nonisolated extension Catalog {
    static let apps: [Setting] = safari + textEdit + terminal + activityMonitor + otherApps + appleApps

    /// Safari keeps its settings where only apps with Full Disk Access can reach them.
    static let safari: [Setting] = [
        .toggle(
            "safari.fullAddress", .safari, "Show the full website address", .user("com.apple.Safari", "ShowFullURLInSmartSearchField"),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.security, .convenience],
            note: "Shows the whole address, not just the domain, so lookalike pages are easier to spot.",
            needs: [.fullDiskAccess], relaunches: [.safari]
        ),
        .toggle(
            "safari.developMenu", .safari, "Show the Develop menu", .recipe(.safariDevelopMenu),
            suggest: true, defaultOn: false, rating: .optional, tags: [.developer],
            note: "Adds Develop to the menu bar and Inspect Element to the right-click menu.",
            needs: [.fullDiskAccess], relaunches: [.safari]
        ),
        .toggle(
            "safari.statusBar", .safari, "Show a link's address when hovering over it", .user("com.apple.Safari", "ShowOverlayStatusBar"),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.security, .convenience],
            note: "See where a link really goes before you click it.",
            needs: [.fullDiskAccess], relaunches: [.safari]
        ),
        .toggle(
            "safari.suggestions", .safari, "Send what you type in the address bar to Apple", .user("com.apple.Safari", "UniversalSearchEnabled"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.privacy],
            note: "This is Safari Suggestions. Off keeps your typing between you and your search engine.",
            needs: [.fullDiskAccess], relaunches: [.safari]
        ),
        .toggle(
            "safari.searchSuggestions", .safari, "Show search engine suggestions", .user("com.apple.Safari", "SuppressSearchSuggestions"),
            on: .bool(false), off: .bool(true), suggest: false, defaultOn: true, rating: .recommended, tags: [.privacy],
            note: "Off stops each letter you type going to the search engine as you type it.",
            needs: [.fullDiskAccess], relaunches: [.safari]
        ),
        .toggle(
            "safari.preloadTopHit", .safari, "Preload the top search result", .user("com.apple.Safari", "PreloadTopHit"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.privacy],
            note: "Off stops Safari visiting a page in the background before you choose it.",
            needs: [.fullDiskAccess], relaunches: [.safari]
        ),
        .toggle(
            "safari.quickWebsiteSearch", .safari, "Quick Website Search", .user("com.apple.Safari", "WebsiteSpecificSearchEnabled"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.privacy],
            note: "Remembers the search boxes of sites you use, so you can search them from the address bar.",
            needs: [.fullDiskAccess], relaunches: [.safari]
        ),
        .toggle(
            "safari.adMeasurement", .safari, "Privacy-preserving ad measurement", .user("com.apple.Safari", "WebKitPreferences.privateClickMeasurementEnabled"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.privacy],
            note: "Lets advertisers learn, in a delayed and anonymized report, that an ad you tapped led to a purchase. Off sends nothing at all.", owner: false,
            needs: [.fullDiskAccess], relaunches: [.safari]
        ),
        .toggle(
            "safari.fraudWarning", .safari, "Warn about fraudulent websites", .user("com.apple.Safari", "WarnAboutFraudulentWebsites"),
            suggest: true, defaultOn: true, rating: .recommended, tags: [.security],
            note: "Checks addresses against a list of known phishing and malware sites, sending only a fragment of each address's fingerprint. Keep it on.", owner: false,
            needs: [.fullDiskAccess], relaunches: [.safari]
        ),
        .toggle(
            "safari.openSafeDownloads", .safari, "Open \"safe\" files after downloading", .user("com.apple.Safari", "AutoOpenSafeDownloads"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.security],
            note: "Off means nothing you download opens until you open it yourself.",
            needs: [.fullDiskAccess], relaunches: [.safari]
        ),
        .toggle(
            "safari.autofillCards", .safari, "AutoFill credit cards", .user("com.apple.Safari", "AutoFillCreditCardData"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.security, .privacy],
            note: "Password AutoFill isn't affected.",
            needs: [.fullDiskAccess], relaunches: [.safari]
        ),
        .toggle(
            "safari.autofillContact", .safari, "AutoFill your contact card", .user("com.apple.Safari", "AutoFillFromAddressBook"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.privacy],
            note: "Sites can't pick up your address and phone number from hidden form fields.",
            needs: [.fullDiskAccess], relaunches: [.safari]
        ),
        .toggle(
            "safari.autofillForms", .safari, "AutoFill other forms", .user("com.apple.Safari", "AutoFillMiscellaneousForms"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.privacy],
            note: "Stops Safari remembering what you type into other forms.",
            needs: [.fullDiskAccess], relaunches: [.safari]
        ),
    ]

    static let textEdit: [Setting] = [
        .toggle(
            "textEdit.richText", .textEdit, "New documents use rich text", .user("com.apple.TextEdit", "RichText"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.developer, .convenience],
            note: "Off makes new documents plain text, like Notepad.",
            needs: [.fullDiskAccess], relaunches: [.textEdit]
        ),
        .toggle(
            "textEdit.openPanel", .textEdit, "Show the file picker when TextEdit opens", .user("com.apple.TextEdit", "NSShowAppCentricOpenPanelInsteadOfUntitledFile"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.speed, .hidden],
            note: "Off opens straight to a blank page.",
            needs: [.fullDiskAccess], relaunches: [.textEdit]
        ),
        .toggle(
            "textEdit.utf8", .textEdit, "Open and save plain text as UTF-8", .recipe(.textEditUTF8),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.developer],
            note: "The encoding everything else uses, so accents and emoji survive.",
            needs: [.fullDiskAccess], relaunches: [.textEdit]
        ),
        .toggle(
            "textEdit.smartQuotes", .textEdit, "Use smart quotes in TextEdit", .user("com.apple.TextEdit", "SmartQuotes"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.developer],
            note: "Off keeps straight quotes when writing code or config files.",
            needs: [.fullDiskAccess], relaunches: [.textEdit]
        ),
        .toggle(
            "textEdit.smartDashes", .textEdit, "Use smart dashes in TextEdit", .user("com.apple.TextEdit", "SmartDashes"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.developer],
            note: "Off keeps -- as two hyphens.",
            needs: [.fullDiskAccess], relaunches: [.textEdit]
        ),
    ]

    static let terminal: [Setting] = [
        .toggle(
            "terminal.secureKeyboardEntry", .terminal, "Secure Keyboard Entry", .user("com.apple.Terminal", "SecureKeyboardEntry"),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.security],
            note: "Other apps can't read what you type in Terminal, like passwords.",
            relaunches: [.terminal]
        ),
        .toggle(
            "terminal.focusFollowsMouse", .terminal, "Focus follows the pointer", .user("com.apple.Terminal", "FocusFollowsMouse"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.convenience, .hidden],
            note: "Typing goes to whichever Terminal window is under the pointer, without clicking it.",
            relaunches: [.terminal]
        ),
    ]

    static let activityMonitor: [Setting] = [
        .choice(
            "activityMonitor.updateFrequency", .activityMonitor, "Update frequency", .user("com.apple.ActivityMonitor", "UpdatePeriod"),
            [Choice(.int(1), "Every Second"), Choice(.int(2), "Every 2 Seconds"), Choice(.int(5), "Every 5 Seconds")],
            suggest: .int(1), default: .int(5), rating: .optional, tags: [.convenience],
            note: "Every 5 seconds is macOS's default.",
            relaunches: [.activityMonitor]
        ),
        .choice(
            "activityMonitor.dockIcon", .activityMonitor, "Dock icon shows", .user("com.apple.ActivityMonitor", "IconType"),
            [Choice(.int(0), "The App Icon"), Choice(.int(2), "Network Usage"), Choice(.int(3), "Disk Activity"), Choice(.int(5), "CPU Usage"), Choice(.int(6), "CPU History")],
            suggest: .int(5), default: .int(0), rating: .optional, tags: [.looks],
            note: "A live graph in the Dock while Activity Monitor is open.",
            relaunches: [.activityMonitor]
        ),
        .toggle(
            "activityMonitor.allProcesses", .activityMonitor, "Show all processes", .user("com.apple.ActivityMonitor", "ShowCategory"),
            on: .int(100), off: .int(102), suggest: true, defaultOn: true, rating: .optional, tags: [.developer],
            note: "Includes system processes, not only your own.",
            relaunches: [.activityMonitor]
        ),
        .toggle(
            "activityMonitor.sortByCPU", .activityMonitor, "Sort by CPU use", .recipe(.activityMonitorSortsByCPU),
            suggest: true, defaultOn: false, rating: .optional, tags: [.convenience],
            note: "The busiest processes at the top.",
            relaunches: [.activityMonitor]
        ),
    ]

    static let otherApps: [Setting] = [
        .toggle(
            "otherApps.messagesSubject", .otherApps, "Messages shows a subject field", .user("com.apple.MobileSMS", "MMSShowSubject"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.hidden],
            note: "Adds a subject line above the message, like an email.",
            needs: [.fullDiskAccess], relaunches: [.messages]
        ),
        .toggle(
            "otherApps.musicNotifications", .otherApps, "Music notifies you when a song starts", .user("com.apple.Music", "userWantsPlaybackNotifications"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.convenience],
            note: "A notification with each song's name and artist.",
            relaunches: [.music]
        ),
        .toggle(
            "otherApps.diskUtilityAllDevices", .otherApps, "Disk Utility shows all devices", .user("com.apple.DiskUtility", "SidebarShowAllDevices"),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.developer],
            note: "Shows whole disks and containers, not only volumes, which you need for erasing or partitioning.",
            relaunches: [.diskUtility]
        ),
        .toggle(
            "otherApps.timeMachineNewDisks", .otherApps, "Time Machine offers new drives for backup", .user("com.apple.TimeMachine", "DoNotOfferNewDisksForBackup"),
            on: .bool(false), off: .bool(true), suggest: false, defaultOn: true, rating: .recommended, tags: [.declutter, .hidden],
            note: "Off stops the question every time you plug in a drive."
        ),
        .toggle(
            "otherApps.printerQuits", .otherApps, "Printer app quits when printing is done", .user("com.apple.print.PrintingPrefs", "Quit When Finished"),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.declutter, .hidden],
            note: "No printer icon left sitting in the Dock."
        ),
    ]

    static let appleApps: [Setting] = AppleApp.allCases.map { app in
        .action(
            "appleApps.delete\(app.name)", .appleApps, "Delete \(app.name)", .deleteApp(app), button: "Delete",
            rating: .optional, tags: [.freesSpace],
            note: app == .garageBand
                ? "Includes its sound library, several gigabytes. Skip it if you use Logic Pro, which shares Apple Loops."
                : "You can download it again for free from the App Store.",
            owner: false, needs: [.cannotUndo]
        )
    }
}
