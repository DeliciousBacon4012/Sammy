import Foundation

// The Dock, windows and Spaces, Finder, the menu bar, and screenshots.
nonisolated extension Catalog {
    static let desktop: [Setting] = dock + windows + finder + menuBar + screenshots

    static let dock: [Setting] = [
        .toggle(
            "dock.autohide", .dock, "Hide the Dock automatically", .user("com.apple.dock", "autohide"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.declutter],
            note: "The Dock slides away until you move the pointer to the edge, so windows get the whole screen.",
            relaunches: [.dock]
        ),
        .number(
            "dock.autohideAnimation", .dock, "Dock slide-in time", .user("com.apple.dock", "autohide-time-modifier"),
            range: 0...2, step: 0.05, unit: .seconds, suggest: .double(0.25),
            default: .double(0.5), rating: .recommended, tags: [.speed, .hidden],
            note: "How long a hidden Dock takes to slide in and out. 0 is instant; macOS uses about 0.5.",
            relaunches: [.dock]
        ),
        .number(
            "dock.autohideDelay", .dock, "Delay before a hidden Dock appears", .user("com.apple.dock", "autohide-delay"),
            range: 0...2, step: 0.025, unit: .seconds, suggest: .double(0.125),
            default: .double(0.5), rating: .recommended, tags: [.speed, .hidden],
            note: "How long the pointer has to rest at the edge first. 0 is instant; macOS waits 0.5.",
            relaunches: [.dock]
        ),
        .toggle(
            "dock.showRecents", .dock, "Show recent apps in the Dock", .user("com.apple.dock", "show-recents"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.declutter],
            note: "Apps you opened lately but didn't keep in the Dock get their own section beside the Trash.",
            relaunches: [.dock]
        ),
        .choice(
            "dock.minimizeEffect", .dock, "Minimize animation", .user("com.apple.dock", "mineffect"),
            [Choice(.string("genie"), "Genie"), Choice(.string("scale"), "Scale"), Choice(.string("suck"), "Suck")],
            suggest: .string("scale"), default: .string("genie"), rating: .optional, tags: [.speed, .looks],
            note: "Scale is quicker and calmer than Genie. Suck is a third effect System Settings doesn't offer.",
            relaunches: [.dock]
        ),
        .toggle(
            "dock.minimizeIntoApp", .dock, "Minimize windows into their app's icon", .user("com.apple.dock", "minimize-to-application"),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.declutter],
            note: "Minimized windows stay with their app instead of piling up beside the Trash. Click the app to get them back.",
            relaunches: [.dock]
        ),
        .toggle(
            "dock.bounceOnLaunch", .dock, "Bounce icons while apps open", .user("com.apple.dock", "launchanim"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.speed, .looks],
            note: "Without the bounce, the dot under the icon still shows an app is opening.",
            relaunches: [.dock]
        ),
        .toggle(
            "dock.dimHiddenApps", .dock, "Fade the icons of hidden apps", .user("com.apple.dock", "showhidden"),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.convenience, .hidden],
            note: "Apps you hide with ⌘H look see-through in the Dock, so you can tell they're tucked away.",
            relaunches: [.dock]
        ),
        .number(
            "dock.iconSize", .dock, "Dock icon size", .user("com.apple.dock", "tilesize"),
            range: 16...128, step: 1, unit: .points, suggest: .int(48),
            default: .int(48), rating: .optional, tags: [.looks],
            note: "From 16 (tiny) to 128 (huge).", owner: false,
            relaunches: [.dock]
        ),
        .choice(
            "dock.position", .dock, "Dock position", .user("com.apple.dock", "orientation"),
            [Choice(.string("bottom"), "Bottom"), Choice(.string("left"), "Left"), Choice(.string("right"), "Right")],
            suggest: .string("bottom"), default: .string("bottom"), rating: .optional, tags: [.looks],
            note: "On a wide screen, the side keeps more height for windows.", owner: false,
            relaunches: [.dock]
        ),
        .toggle(
            "dock.onlyOpenApps", .dock, "Show only open apps in the Dock", .user("com.apple.dock", "static-only"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.declutter, .hidden],
            note: "Nothing stays pinned; the Dock lists only the apps that are running.", owner: false,
            relaunches: [.dock]
        ),
        .toggle(
            "dock.magnification", .dock, "Magnify icons under the pointer", .user("com.apple.dock", "magnification"),
            suggest: false, defaultOn: false, rating: .optional, tags: [.looks],
            note: "Icons grow as the pointer passes over them.", owner: false,
            relaunches: [.dock]
        ),
        .toggle(
            "dock.springLoading", .dock, "Spring-loading on every Dock item", .user("com.apple.dock", "enable-spring-load-actions-on-all-items"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.convenience, .hidden],
            note: "Hold a dragged file over any app in the Dock to bring its windows forward, then drop it where you want.", owner: false,
            relaunches: [.dock]
        ),
        .toggle(
            "dock.singleApp", .dock, "Clicking an app hides all the others", .user("com.apple.dock", "single-app"),
            suggest: false, defaultOn: false, rating: .optional, tags: [.declutter, .hidden],
            note: "One app on screen at a time: switching from the Dock hides every other app.", owner: false,
            relaunches: [.dock]
        ),
        .toggle(
            "dock.processIndicators", .dock, "Show a dot under open apps", .user("com.apple.dock", "show-process-indicators"),
            suggest: true, defaultOn: true, rating: .optional, tags: [.looks],
            note: "The small dot under an app's icon while it's open. Off makes open and closed apps look the same.", owner: false,
            relaunches: [.dock]
        ),
        .action(
            "dock.clearApps", .dock, "Remove all apps from the Dock", .dockClearApps, button: "Remove All",
            rating: .optional, tags: [.declutter],
            note: "Start with an empty Dock and drag back only what you use. Finder and the Trash always stay.",
            relaunches: [.dock]
        ),
    ]

    static let windows: [Setting] = [
        .toggle(
            "windows.rearrangeSpaces", .windows, "Rearrange Spaces by recent use", .user("com.apple.dock", "mru-spaces"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.convenience],
            note: "Off keeps your desktops in the order you put them, so each is always in the same place.",
            relaunches: [.dock]
        ),
        .action(
            "windows.hotCornersOff", .windows, "Turn off all four hot corners", .hotCornersOff, button: "Turn Off",
            rating: .optional, tags: [.convenience],
            note: "No more Mission Control, Notes, or the screen saver appearing when the pointer reaches a corner.",
            relaunches: [.dock]
        ),
        .number(
            "windows.missionControlSpeed", .windows, "Mission Control animation time", .user("com.apple.dock", "expose-animation-duration"),
            range: 0...1, step: 0.05, unit: .seconds, suggest: .double(0.15),
            rating: .optional, tags: [.speed, .hidden],
            note: "How long Mission Control takes to spread windows out. 0 is instant.", owner: false,
            relaunches: [.dock]
        ),
        .toggle(
            "windows.tileByEdgeDrag", .windows, "Tile windows by dragging them to an edge", .user("com.apple.WindowManager", "EnableTilingByEdgeDrag"),
            suggest: true, defaultOn: true, rating: .optional, tags: [.convenience],
            note: "Drag a window to the left or right edge to make it fill that half.", owner: false
        ),
        .toggle(
            "windows.fillByTopDrag", .windows, "Fill the screen by dragging a window to the top", .user("com.apple.WindowManager", "EnableTopTilingByEdgeDrag"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.convenience],
            note: "Off stops windows filling the screen when you move them near the menu bar by accident.", owner: false
        ),
        .toggle(
            "windows.groupByApp", .windows, "Group windows by app in Mission Control", .user("com.apple.dock", "expose-group-apps"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.convenience],
            note: "Each app's windows sit together instead of spreading across the screen.", owner: false,
            relaunches: [.dock]
        ),
        .toggle(
            "windows.clickWallpaper", .windows, "Click the wallpaper to reveal the desktop", .user("com.apple.WindowManager", "EnableStandardClickToShowDesktop"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.convenience],
            note: "Off stops every window flying off screen when you miss and click the desktop."
        ),
        .toggle(
            "windows.tiledMargins", .windows, "Leave gaps between tiled windows", .user("com.apple.WindowManager", "EnableTiledWindowMargins"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.looks],
            note: "Off puts tiled windows edge to edge, using every pixel.", owner: false
        ),
        .toggle(
            "windows.desktopWidgets", .windows, "Show widgets on the desktop", .user("com.apple.WindowManager", "StandardHideWidgets"),
            on: .bool(false), off: .bool(true), suggest: false, defaultOn: true, rating: .optional, tags: [.declutter],
            note: "Widgets you add sit on the desktop behind your windows. Off keeps them in Notification Center only.", owner: false,
            relaunches: [.windowManager]
        ),
        .toggle(
            "windows.stageManagerWidgets", .windows, "Show widgets in Stage Manager", .user("com.apple.WindowManager", "StageManagerHideWidgets"),
            on: .bool(false), off: .bool(true), suggest: false, defaultOn: true, rating: .optional, tags: [.declutter],
            note: "With Stage Manager on, desktop widgets show beside your apps. Off hides them there.", owner: false,
            relaunches: [.windowManager]
        ),
        .number(
            "windows.resizeTime", .windows, "Sheet and dialog animation time", .global("NSWindowResizeTime"),
            range: 0.001...1, step: 0.05, unit: .seconds, suggest: .double(0.001),
            default: .double(0.2), rating: .recommended, tags: [.speed, .hidden],
            note: "How long sheets and dialogs take to slide open. Near zero makes them snap open."
        ),
        .toggle(
            "windows.openAnimations", .windows, "Animate windows opening and closing", .global("NSAutomaticWindowAnimationsEnabled"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.speed, .hidden],
            note: "Off makes new windows and popovers appear at once."
        ),
        .toggle(
            "windows.expandedSave", .windows, "Always show the full Save dialog", .recipe(.expandedSaveDialog),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.convenience, .hidden],
            note: "Opens with the folder browser instead of the small box with only a name and a location menu."
        ),
        .toggle(
            "windows.expandedPrint", .windows, "Always show the full Print dialog", .recipe(.expandedPrintDialog),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.convenience, .hidden],
            note: "Shows every print option right away instead of behind Show Details."
        ),
        .toggle(
            "windows.saveToCloud", .windows, "Save new documents to iCloud Drive", .global("NSDocumentSaveNewDocumentsToCloud"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.privacy, .convenience, .hidden],
            note: "Off makes Save dialogs start on your Mac instead of in iCloud Drive.", owner: false
        ),
        .choice(
            "windows.scrollBars", .windows, "Show scroll bars", .global("AppleShowScrollBars"),
            [Choice(.string("Automatic"), "Automatically"), Choice(.string("WhenScrolling"), "When Scrolling"), Choice(.string("Always"), "Always")],
            suggest: .string("Always"), default: .string("Automatic"), rating: .optional, tags: [.convenience],
            note: "Always shows how long a page is and where you are in it.", owner: false
        ),
        .choice(
            "windows.preferTabs", .windows, "Open documents in tabs", .global("AppleWindowTabbingMode"),
            [Choice(.string("manual"), "Never"), Choice(.string("fullscreen"), "In Full Screen"), Choice(.string("always"), "Always")],
            suggest: .string("fullscreen"), default: .string("fullscreen"), rating: .optional, tags: [.declutter],
            note: "Always opens new documents as tabs in the window you're in, instead of new windows. Apps use it once they're reopened.", owner: false
        ),
        .toggle(
            "windows.askToKeepChanges", .windows, "Ask to keep changes when closing documents", .global("NSCloseAlwaysConfirmsChanges"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.convenience],
            note: "Off saves every change quietly when you close a document. On asks first, so a stray edit isn't kept without you knowing.", owner: false
        ),
        .toggle(
            "windows.dragWithGesture", .windows, "Move windows by dragging anywhere with ⌃⌘", .global("NSWindowShouldDragOnGesture"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.convenience, .hidden],
            note: "Hold Control and Command and drag anywhere in a window, not only its title bar. A few apps use ⌃⌘-click for their own menus.", owner: false,
            needs: [.logout]
        ),
    ]

    static let finder: [Setting] = [
        .toggle(
            "finder.showExtensions", .finder, "Show all file extensions", .global("AppleShowAllExtensions"),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.security, .convenience],
            note: "Shows .pdf, .zip, and the rest, so a file called invoice.pdf.app can't pass for a document.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.showHiddenFiles", .finder, "Show hidden files", .user("com.apple.finder", "AppleShowAllFiles"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.developer, .hidden],
            note: "Shows dotfiles and system files, dimmed. ⌘⇧. flips this in any Finder window.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.pathBar", .finder, "Show the path bar", .user("com.apple.finder", "ShowPathbar"),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.convenience],
            note: "Shows where the current folder is, and you can drag files onto any folder in it.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.statusBar", .finder, "Show the status bar", .user("com.apple.finder", "ShowStatusBar"),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.convenience],
            note: "Shows how many items are in a folder and how much space is left.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.fullPathInTitle", .finder, "Show the full folder path in the title", .user("com.apple.finder", "_FXShowPosixPathInTitle"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.convenience, .developer, .hidden],
            note: "Window titles read like /Users/you/Documents instead of just Documents.",
            relaunches: [.finder]
        ),
        .choice(
            "finder.defaultView", .finder, "View for new windows", .user("com.apple.finder", "FXPreferredViewStyle"),
            [Choice(.string("Nlsv"), "List"), Choice(.string("icnv"), "Icons"), Choice(.string("clmv"), "Columns"), Choice(.string("glyv"), "Gallery")],
            suggest: .string("Nlsv"), default: .string("icnv"), rating: .optional, tags: [.convenience],
            note: "Folders you've set a view for keep it.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.foldersFirst", .finder, "Keep folders on top when sorting", .user("com.apple.finder", "_FXSortFoldersFirst"),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.convenience],
            note: "Folders come before files whatever you sort by, like on Windows.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.autoSizeColumns", .finder, "Size columns to fit file names", .user("com.apple.finder", "_FXEnableColumnAutoSizing"),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.convenience, .hidden],
            note: "In column view, each column widens to show its longest name.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.openInTabs", .finder, "Open folders in tabs instead of new windows", .user("com.apple.finder", "FinderSpawnTab"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.convenience],
            note: "Applies when you ⌘-double-click a folder.",
            relaunches: [.finder]
        ),
        .choice(
            "finder.searchScope", .finder, "When searching, look in", .user("com.apple.finder", "FXDefaultSearchScope"),
            [Choice(.string("SCcf"), "The Current Folder"), Choice(.string("SCsp"), "The Previous Search Scope"), Choice(.string("SCev"), "This Mac")],
            suggest: .string("SCcf"), default: .string("SCev"), rating: .recommended, tags: [.convenience],
            note: "Searching a folder looks in that folder, not the whole Mac.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.emptyTrashAfter30Days", .finder, "Delete Trash items after 30 days", .user("com.apple.finder", "FXRemoveOldTrashItems"),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.freesSpace],
            note: "The Trash empties itself of anything older than 30 days.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.extensionWarning", .finder, "Warn before changing a file extension", .user("com.apple.finder", "FXEnableExtensionChangeWarning"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.convenience],
            note: "Off renames .txt to .md without asking first.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.emptyTrashWarning", .finder, "Warn before emptying the Trash", .user("com.apple.finder", "WarnOnEmptyTrash"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.convenience],
            note: "Off empties the Trash straight away. There's no undo either way.", owner: false,
            relaunches: [.finder]
        ),
        .toggle(
            "finder.titleBarIcons", .finder, "Show folder icons in window titles", .user("com.apple.universalaccess", "showWindowTitlebarIcons"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.convenience, .looks],
            note: "Brings back the small icon beside a window's title, which you can drag like the file itself.",
            needs: [.fullDiskAccess], relaunches: [.finder]
        ),
        .number(
            "finder.titleHoverDelay", .finder, "Delay before the title icon appears", .global("NSToolbarTitleViewRolloverDelay"),
            range: 0...2, step: 0.025, unit: .seconds, suggest: .double(0.125),
            default: .double(0.5), rating: .optional, tags: [.speed, .hidden],
            note: "How long you hover over a window's title before its icon shows.",
            relaunches: [.finder]
        ),
        .choice(
            "finder.sidebarIconSize", .finder, "Sidebar icon size", .global("NSTableViewDefaultSizeMode"),
            [Choice(.int(1), "Small"), Choice(.int(2), "Medium"), Choice(.int(3), "Large")],
            suggest: .int(1), default: .int(2), rating: .optional, tags: [.looks],
            note: "Also changes the sidebar in Mail and other apps.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.recentTags", .finder, "Show recent tags in the sidebar", .user("com.apple.finder", "ShowRecentTags"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.declutter],
            note: "Hides the list of colored tags at the bottom of the sidebar.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.desktopIcons", .finder, "Show icons on the desktop", .user("com.apple.finder", "CreateDesktop"),
            suggest: true, defaultOn: true, rating: .optional, tags: [.declutter, .hidden],
            note: "Off keeps the desktop clear; the Desktop folder still opens in Finder.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.internalDrive", .finder, "Show the internal drive on the desktop", .user("com.apple.finder", "ShowHardDrivesOnDesktop"),
            suggest: false, defaultOn: false, rating: .recommended, tags: [.declutter],
            note: "Macintosh HD is always in Finder's sidebar.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.externalDrives", .finder, "Show external drives on the desktop", .user("com.apple.finder", "ShowExternalHardDrivesOnDesktop"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.declutter],
            note: "They still show in Finder's sidebar, with an eject button.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.removableMedia", .finder, "Show USB sticks and SD cards on the desktop", .user("com.apple.finder", "ShowRemovableMediaOnDesktop"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.declutter],
            note: "They still show in Finder's sidebar, with an eject button.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.newWindowsHome", .finder, "New Finder windows open your Home folder", .recipe(.finderNewWindowsHome),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.convenience],
            note: "Instead of Recents, which mixes files from everywhere.",
            relaunches: [.finder]
        ),
        .toggle(
            "finder.showLibrary", .finder, "Show your Library folder", .recipe(.libraryFolderVisible),
            suggest: true, defaultOn: false, rating: .optional, tags: [.developer],
            note: "~/Library is where apps keep their data and leave things behind when deleted."
        ),
        .toggle(
            "finder.allowQuit", .finder, "Let ⌘Q quit Finder", .user("com.apple.finder", "QuitMenuItem"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.convenience, .hidden],
            note: "Adds Quit Finder to its menu. Quitting also hides the desktop icons until Finder opens again.", owner: false,
            relaunches: [.finder]
        ),
        .toggle(
            "finder.removeOldTrash", .finder, "Empty the Trash of items older than 30 days", .user("com.apple.finder", "FXRemoveOldTrashItems"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.freesSpace],
            note: "Anything in the Trash for 30 days is deleted for good, so it stops taking space without you thinking about it.", owner: false,
            relaunches: [.finder],
            retired: "The same setting as Delete Trash items after 30 days."
        ),
    ]

    static let menuBar: [Setting] = [
        .toggle(
            "menuBar.controlCenterIcons", .menuBar, "Show Control Center icons in the menu bar", .recipe(.controlCenterIcons),
            suggest: false, defaultOn: true, rating: .optional, tags: [.declutter],
            note: "Now Playing, Bluetooth, Sound, AirDrop, Display, Focus, Stage Manager, and Screen Mirroring. They stay in Control Center.",
            needs: [.logout], relaunches: [.controlCenter]
        ),
        .toggle(
            "menuBar.menuIcons", .menuBar, "Show icons in menus", .global("NSMenuEnableActionImages"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.looks, .declutter, .hidden],
            note: "macOS 26 puts a small icon beside most menu commands. Off brings back plain text menus, in apps as they open.", owner: false
        ),
        .number(
            "menuBar.iconSpacing", .menuBar, "Space between menu bar icons", .host(PreferenceKey.globalDomain, "NSStatusItemSpacing"),
            range: 0...24, step: 1, unit: .points, suggest: .int(8), default: .int(16),
            rating: .optional, tags: [.declutter, .hidden],
            note: "Less space fits more icons beside the notch.", owner: false,
            needs: [.logout]
        ),
        .number(
            "menuBar.iconPadding", .menuBar, "Padding around menu bar icons", .host(PreferenceKey.globalDomain, "NSStatusItemSelectionPadding"),
            range: 0...24, step: 1, unit: .points, suggest: .int(10), default: .int(16),
            rating: .optional, tags: [.declutter, .hidden],
            note: "The highlight around an icon you click. Smaller keeps icons closer together.", owner: false,
            needs: [.logout]
        ),
        .toggle(
            "menuBar.wifiIcon", .menuBar, "Show the Wi-Fi icon", .host("com.apple.controlcenter", "NSStatusItem Visible WiFi"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.declutter],
            note: "Wi-Fi stays in Control Center.", owner: false,
            needs: [.logout], relaunches: [.controlCenter]
        ),
        .toggle(
            "menuBar.batteryIcon", .menuBar, "Show the battery icon", .host("com.apple.controlcenter", "NSStatusItem Visible Battery"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.declutter],
            note: "Battery stays in Control Center.", owner: false,
            needs: [.logout], relaunches: [.controlCenter]
        ),
        .toggle(
            "menuBar.spotlightIcon", .menuBar, "Show the Spotlight icon", .host("com.apple.Spotlight", "MenuItemHidden"),
            on: .int(0), off: .int(1), suggest: false, defaultOn: true, rating: .optional, tags: [.declutter],
            note: "⌘Space still opens Spotlight.",
            needs: [.logout]
        ),
        .toggle(
            "menuBar.siriIcon", .menuBar, "Show Siri in the menu bar", .user("com.apple.Siri", "StatusMenuVisible"),
            suggest: false, defaultOn: false, rating: .optional, tags: [.declutter],
            note: "Siri still answers its keyboard shortcut and voice.",
            relaunches: [.systemUIServer]
        ),
        .text(
            "menuBar.clockFormat", .menuBar, "Clock format", .user("com.apple.menuextra.clock", "DateFormat"),
            kind: .dateFormat, suggest: .string("EEE d MMM HH:mm:ss"),
            rating: .optional, tags: [.looks, .hidden],
            note: "A date pattern; the suggestion reads like Sun 27 Sep 21:10:05.",
            relaunches: [.controlCenter],
            retired: "macOS 11 and later ignore the clock's format; its switches set it instead."
        ),
        .toggle(
            "menuBar.clockDetails", .menuBar, "Clock shows 24-hour time, seconds, weekday, and date", .recipe(.clockDetails),
            suggest: true, defaultOn: false, rating: .optional, tags: [.convenience],
            note: "Newer macOS uses these switches instead of the format above; setting both covers every version.",
            relaunches: [.controlCenter]
        ),
        .toggle(
            "menuBar.autoHide", .menuBar, "Hide the menu bar automatically", .global("_HIHideMenuBar"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.declutter],
            note: "The menu bar slides down when the pointer reaches the top of the screen.", owner: false,
            needs: [.logout]
        ),
    ]

    static let screenshots: [Setting] = [
        .text(
            "screenshots.folder", .screenshots, "Save screenshots to", .recipe(.screenshotFolder),
            kind: .folder, suggest: .string("~/Screenshots"),
            default: .string("~/Desktop"), rating: .optional, tags: [.declutter],
            note: "Keeps screenshots off the desktop. The folder is created if it isn't there.",
            relaunches: [.systemUIServer]
        ),
        .choice(
            "screenshots.format", .screenshots, "Screenshot file type", .user("com.apple.screencapture", "type"),
            [Choice(.string("png"), "PNG"), Choice(.string("jpg"), "JPEG"), Choice(.string("heic"), "HEIC"), Choice(.string("pdf"), "PDF")],
            suggest: .string("png"), default: .string("png"), rating: .optional, tags: [.hidden],
            note: "JPEG and HEIC make much smaller files; PNG keeps text perfectly sharp.",
            relaunches: [.systemUIServer]
        ),
        .toggle(
            "screenshots.windowShadow", .screenshots, "Add a shadow to window screenshots", .user("com.apple.screencapture", "disable-shadow"),
            on: .bool(false), off: .bool(true), suggest: false, defaultOn: true, rating: .optional, tags: [.looks, .hidden],
            note: "Off saves just the window, without the wide transparent border around it.",
            relaunches: [.systemUIServer]
        ),
        .toggle(
            "screenshots.thumbnail", .screenshots, "Show a thumbnail after taking a screenshot", .user("com.apple.screencapture", "show-thumbnail"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.speed],
            note: "Off saves the file at once instead of after the thumbnail goes away, about five seconds later.", owner: false,
            relaunches: [.systemUIServer]
        ),
    ]
}
