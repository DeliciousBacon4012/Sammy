import Foundation

// Privacy, security, and the network.
nonisolated extension Catalog {
    static let privacyAndSecurity: [Setting] = privacy + security + network + sharing

    static let privacy: [Setting] = [
        .toggle(
            "privacy.personalizedAds", .privacy, "Personalized ads from Apple", .user("com.apple.AdLib", "allowApplePersonalizedAdvertising"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.privacy],
            note: "Apple's ads in the App Store, Apple News, and Stocks stop using what Apple knows about you."
        ),
        .toggle(
            "privacy.siri", .privacy, "Siri", .recipe(.siri),
            suggest: false, defaultOn: false, rating: .optional, tags: [.privacy],
            note: "Off turns off Siri and \"Hey Siri\". Keep it on if you use Siri.",
            needs: [.logout]
        ),
        .toggle(
            "privacy.siriRecordings", .privacy, "Share Siri and Dictation recordings with Apple", .user("com.apple.assistant.support", "Siri Data Sharing Opt-In Status"),
            on: .int(1), off: .int(2), suggest: false, defaultOn: false, rating: .recommended, tags: [.privacy],
            note: "Apple uses them to improve Siri, and people may listen to some of them."
        ),
        .toggle(
            "privacy.improveSearch", .privacy, "Help Apple improve Search", .user("com.apple.assistant.support", "Search Queries Data Sharing Status"),
            on: .int(1), off: .int(2), suggest: false, defaultOn: false, rating: .recommended, tags: [.privacy],
            note: "Sends what you search for in Spotlight and Safari to Apple, to improve its results.", owner: false
        ),
        .toggle(
            "privacy.enhancedVisualSearch", .privacy, "Enhanced Visual Search in Photos", .user("com.apple.photos.shareddefaults", "IPXDefaultEnhancedVisualSearchEnabled"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.privacy],
            note: "Photos recognizes landmarks by sending encrypted pieces of your pictures to Apple. Off keeps photo analysis on your Mac.", owner: false,
            relaunches: [.photos]
        ),
        .toggle(
            "privacy.siriWhenLocked", .privacy, "Siri while the Mac is locked", .user("com.apple.Siri", "LockscreenEnabled"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.security, .opsec],
            note: "Siri answers even when the Mac is locked. Off means nobody can ask it anything without unlocking first.", owner: false
        ),
        .toggle(
            "privacy.crashDialog", .privacy, "Offer to send crash reports to Apple", .user("com.apple.CrashReporter", "DialogType"),
            on: .string("basic"), off: .string("none"), suggest: false, defaultOn: true, rating: .optional, tags: [.privacy, .declutter],
            note: "The window that appears when an app crashes, offering to send the report. Off stops it; reports stay on your Mac.", owner: false
        ),
        .toggle(
            "privacy.lookUpSuggestions", .privacy, "Look Up suggestions", .user("com.apple.lookup.shared", "LookupSuggestionsDisabled"),
            on: .bool(false), off: .bool(true), suggest: false, defaultOn: true, rating: .recommended, tags: [.privacy, .hidden],
            note: "Off stops the words you look up being sent to Apple for suggestions."
        ),
        .choice(
            "privacy.airDrop", .privacy, "Who can find this Mac with AirDrop", .user("com.apple.sharingd", "DiscoverableMode"),
            [Choice(.string("Contacts Only"), "Contacts Only"), Choice(.string("Everyone"), "Everyone"), Choice(.string("Off"), "No One")],
            suggest: .string("Contacts Only"), default: .string("Contacts Only"), rating: .recommended, tags: [.privacy, .opsec],
            note: "Everyone lets strangers nearby see your Mac's name and send it files.",
            relaunches: [.sharingd]
        ),
        .toggle(
            "privacy.reopenAtLogin", .privacy, "Reopen windows when logging back in", .user("com.apple.loginwindow", "TALLogoutSavesState"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.privacy, .convenience],
            note: "Off starts each login with nothing open, rather than what was on screen before."
        ),
        .toggle(
            "privacy.restoreWindows", .privacy, "Apps reopen their windows when relaunched", .global("NSQuitAlwaysKeepsWindows"),
            suggest: false, defaultOn: false, rating: .optional, tags: [.privacy, .declutter],
            note: "Off makes apps start clean instead of bringing back what you had open last time."
        ),
        .toggle(
            "privacy.photosOnPlugIn", .privacy, "Open Photos when a phone or camera is plugged in", .host("com.apple.ImageCapture", "disableHotPlug"),
            on: .bool(false), off: .bool(true), suggest: false, defaultOn: true, rating: .recommended, tags: [.convenience, .hidden],
            note: "Plugging in an iPhone to charge no longer launches Photos."
        ),
        .toggle(
            "privacy.dsStoreNetwork", .privacy, "Leave .DS_Store files on network drives", .user("com.apple.desktopservices", "DSDontWriteNetworkStores"),
            on: .bool(false), off: .bool(true), suggest: false, defaultOn: true, rating: .recommended, tags: [.opsec, .privacy, .hidden],
            note: "These hidden files record folder names and how you view them, for anyone else on the share to read."
        ),
        .toggle(
            "privacy.dsStoreUSB", .privacy, "Leave .DS_Store files on USB drives", .user("com.apple.desktopservices", "DSDontWriteUSBStores"),
            on: .bool(false), off: .bool(true), suggest: false, defaultOn: true, rating: .recommended, tags: [.opsec, .hidden],
            note: "Keeps drives you hand to others, or plug into a PC, free of macOS's hidden files."
        ),
        .toggle(
            "privacy.handoff", .privacy, "Handoff between your Apple devices", .recipe(.handoff),
            suggest: false, defaultOn: true, rating: .optional, tags: [.privacy, .opsec],
            note: "Off also turns off Universal Clipboard, so what you copy stays on this Mac.", owner: false,
            needs: [.logout]
        ),
        .toggle(
            "privacy.autoTimeZone", .privacy, "Set the time zone from your location", .system("/Library/Preferences/com.apple.timezone.auto", "Active"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.privacy, .opsec],
            note: "Location Services checks where you are to keep the time zone right. Off keeps the time zone you set.", owner: false
        ),
        .toggle(
            "privacy.powerNap", .privacy, "Power Nap", .recipe(.power(.powerNap)),
            suggest: false, defaultOn: true, rating: .optional, tags: [.privacy, .opsec],
            note: "While asleep, the Mac wakes now and then to fetch mail, iCloud, and updates. Off keeps it quiet and off the network until you wake it.", owner: false
        ),
        .toggle(
            "privacy.tcpKeepAlive", .privacy, "Stay connected while asleep", .recipe(.power(.tcpKeepAlive)),
            suggest: false, defaultOn: true, rating: .optional, tags: [.privacy, .opsec],
            note: "Keeps network connections open during sleep, for Find My and messages. Off takes a sleeping Mac off the network, but Find My can't locate it then.", owner: false
        ),
        .action(
            "privacy.notificationPreviews", .privacy, "Notification previews on the lock screen", .openSettings(.notifications), button: "Open Notifications",
            rating: .recommended, tags: [.privacy, .opsec],
            note: "Previews show message text to anyone looking at a locked Mac. Set Show Previews to When Unlocked in Notifications settings.",
            owner: false
        ),
        .toggle(
            "privacy.lockImmediately", .privacy, "Ask for the password as soon as the screen locks", .recipe(.screenLockImmediately),
            suggest: true, rating: .recommended, tags: [.security, .opsec],
            note: "No grace period after sleep or the screen saver, when anyone could still open the Mac.",
            needs: [.loginPassword]
        ),
    ]

    static let security: [Setting] = [
        .toggle(
            "security.firewall", .security, "Firewall", .recipe(.firewall),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.security],
            note: "Blocks unwanted incoming connections. It doesn't watch outgoing ones; an app like Little Snitch does."
        ),
        .toggle(
            "security.stealthMode", .security, "Firewall stealth mode", .recipe(.stealthMode),
            suggest: true, defaultOn: false, rating: .recommended, tags: [.security, .opsec],
            note: "Your Mac ignores pings and port scans, so it's harder to find on public Wi-Fi."
        ),
        .toggle(
            "security.firewallBlockAll", .security, "Firewall blocks all incoming connections", .recipe(.firewallBlockAll),
            suggest: true, defaultOn: false, rating: .optional, tags: [.security, .opsec],
            note: "Nothing on the network can reach your Mac, but AirDrop, screen sharing, and other sharing stop working.", owner: false
        ),
        .toggle(
            "security.passwordHints", .security, "Show password hints after wrong tries", .system("/Library/Preferences/com.apple.loginwindow", "RetriesUntilHint"),
            on: .int(3), off: .int(0), suggest: false, defaultOn: true, rating: .recommended, tags: [.security, .opsec],
            note: "After three wrong passwords, the login window shows your hint, which can help someone guess the password.", owner: false
        ),
        .toggle(
            "security.destroyFVKeyOnStandby", .security, "Ask for the password after standby", .recipe(.power(.destroyFVKeyOnStandby)),
            suggest: true, defaultOn: false, rating: .optional, tags: [.security, .opsec],
            note: "After a few hours asleep the Mac goes into standby; with this on, FileVault forgets its key then, so waking needs your password, and Power Nap stops during standby. Apple doesn't say whether Macs with Apple silicon follow it.",
            owner: false
        ),
        .action(
            "security.autoLogin", .security, "Turn off automatic login", .disableAutoLogin, button: "Turn Off",
            rating: .recommended, tags: [.security],
            note: "Automatic login opens your account at startup without a password. FileVault already prevents it; this makes sure.",
            owner: false, needs: [.cannotUndo]
        ),
        .toggle(
            "security.guestUser", .security, "Allow the Guest user", .system("/Library/Preferences/com.apple.loginwindow", "GuestEnabled"),
            suggest: false, defaultOn: false, rating: .recommended, tags: [.security],
            note: "A guest could use your Mac without a password."
        ),
        .toggle(
            "security.loginNameAndPassword", .security, "Login screen asks for name and password", .system("/Library/Preferences/com.apple.loginwindow", "SHOWFULLNAME"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.opsec, .security],
            note: "Hides the list of accounts, so someone at the login screen doesn't learn your account name.", owner: false
        ),
        .text(
            "security.lockMessage", .security, "Message on the lock screen", .system("/Library/Preferences/com.apple.loginwindow", "LoginwindowText"),
            kind: .message, suggest: nil, default: .string(""),
            rating: .optional, tags: [.security],
            note: "Shows under the password field, so whoever finds a lost Mac knows how to return it, like an email address. Empty shows nothing.", owner: false
        ),
        .toggle(
            "security.autoSecurityUpdates", .security, "Install security fixes automatically", .recipe(.autoSecurityUpdates),
            suggest: true, defaultOn: true, rating: .recommended, tags: [.security],
            note: "Security responses and system data files install on their own. Full macOS upgrades still ask."
        ),
        .toggle(
            "security.autoDownloadUpdates", .security, "Download macOS updates automatically", .system("/Library/Preferences/com.apple.SoftwareUpdate", "AutomaticDownload"),
            suggest: true, defaultOn: true, rating: .recommended, tags: [.security],
            note: "Updates download in the background, so a security fix is ready to install the moment you are.", owner: false
        ),
        .toggle(
            "security.autoInstallMacOS", .security, "Install macOS updates automatically", .system("/Library/Preferences/com.apple.SoftwareUpdate", "AutomaticallyInstallMacOSUpdates"),
            suggest: true, defaultOn: false, rating: .optional, tags: [.security, .convenience],
            note: "Installs downloaded updates overnight, restarting if needed. Off lets you pick the time, so an update never surprises you mid-task.", owner: false
        ),
        .toggle(
            "security.shareAnalytics", .security, "Share Mac analytics and crash reports", .recipe(.shareAnalytics),
            suggest: false, rating: .recommended, tags: [.privacy],
            note: "The same as Share Mac Analytics in Privacy & Security."
        ),
        .toggle(
            "security.remoteLogin", .security, "Remote Login (SSH)", .recipe(.remoteLogin),
            suggest: false, defaultOn: false, rating: .recommended, tags: [.security],
            note: "Lets others sign in to this Mac over the network. Off on a new Mac.", owner: false,
            needs: [.fullDiskAccess]
        ),
        .toggle(
            "security.gatekeeper", .security, "Only open apps from the App Store and known developers", .recipe(.gatekeeper),
            suggest: true, defaultOn: true, rating: .recommended, tags: [.security],
            note: "Off lets any app open, including malware. Afterwards, choose Anywhere in Privacy & Security.", owner: false,
            waits: true
        ),
        .toggle(
            "security.downloadWarning", .security, "Warn when opening downloaded files", .user("com.apple.LaunchServices", "LSQuarantine"),
            suggest: false, defaultOn: true, rating: .risky, tags: [.convenience],
            note: "The \"downloaded from the internet, are you sure?\" question. Newer macOS may ask anyway.", owner: false,
            needs: [.logout], waits: true,
            retired: "Newer macOS ignores this and always asks."
        ),
    ]

    static let network: [Setting] = [
        .action(
            "network.privateWiFiAddress", .network, "Private Wi-Fi Address", .openSettings(.wifi), button: "Open Wi-Fi Settings",
            rating: .recommended, tags: [.privacy, .opsec],
            note: "Each network sees a different, changing hardware address, so you can't be followed from one to the next. Rotating is macOS's default for networks you haven't changed. Since macOS 15.6 only Wi-Fi settings can change it: check each saved network's Details.",
            owner: false
        ),
        .toggle(
            "network.airPlayReceiver", .network, "AirPlay Receiver", .host("com.apple.controlcenter", "AirplayRecieverEnabled"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.security, .opsec],
            note: "Lets nearby devices stream to your Mac, which keeps it listening on the network for them. Off closes that door.", owner: false,
            relaunches: [.controlCenter]
        ),
        .text(
            "network.computerName", .network, "This Mac's name on networks", .recipe(.computerName),
            kind: .computerName, suggest: .string("MacBook"),
            rating: .recommended, tags: [.opsec, .privacy],
            note: "Every network you join can see it. The default often includes your name, like \"Jane's MacBook Pro\"."
        ),
        .toggle(
            "network.wakeForNetwork", .network, "Wake for network access", .recipe(.wakeForNetwork),
            suggest: false, rating: .recommended, tags: [.security],
            note: "Off keeps the Mac asleep when something on the network asks for it."
        ),
        .choice(
            "network.dns", .network, "DNS servers for Wi-Fi", .recipe(.wifiDNS),
            [
                Choice(.strings(["9.9.9.9", "149.112.112.112"]), "Quad9, blocks known malware"),
                Choice(.strings(["1.1.1.1", "1.0.0.1"]), "Cloudflare"),
                Choice(.strings([]), "Automatic, from the router"),
            ],
            allowsOther: true, suggest: .strings(["9.9.9.9", "149.112.112.112"]),
            rating: .optional, tags: [.privacy, .security],
            note: "Who answers when your Mac looks up a website's address. A VPN uses its own while connected. Lookups stay readable to the network; Encrypted DNS, in Network Identity, hides them.", owner: false,
            waits: true
        ),
        .toggle(
            "network.captivePortal", .network, "Pop up Wi-Fi login pages", .system("/Library/Preferences/SystemConfiguration/com.apple.captive.control", "Active"),
            suggest: false, defaultOn: true, rating: .risky, tags: [.privacy, .opsec],
            note: "Off stops the Mac checking in with captive.apple.com on every network, but hotel and airport Wi-Fi login pages won't appear.", owner: false,
            waits: true
        ),
        .toggle(
            "network.bonjour", .network, "Announce this Mac with Bonjour", .system("/Library/Preferences/com.apple.mDNSResponder", "NoMulticastAdvertisements"),
            on: .bool(false), off: .bool(true), suggest: false, defaultOn: true, rating: .risky, tags: [.opsec, .privacy],
            note: "Off is more private on public Wi-Fi, but can break AirDrop, AirPlay, and finding printers.", owner: false,
            waits: true
        ),
    ]

    /// Services that let other computers in. All off on a new Mac; these make sure they stay off.
    static let sharing: [Setting] = [
        .toggle(
            "sharing.screenSharing", .sharing, "Screen Sharing", .recipe(.sharingService(.screenSharing)),
            suggest: false, defaultOn: false, rating: .recommended, tags: [.security],
            note: "Lets others see and control your screen over the network.", owner: false
        ),
        .toggle(
            "sharing.fileSharing", .sharing, "File Sharing", .recipe(.sharingService(.fileSharing)),
            suggest: false, defaultOn: false, rating: .recommended, tags: [.security],
            note: "Shares folders with other computers over the network.", owner: false
        ),
        .toggle(
            "sharing.remoteAppleEvents", .sharing, "Remote Apple Events", .recipe(.remoteAppleEvents),
            suggest: false, defaultOn: false, rating: .recommended, tags: [.security],
            note: "Lets apps on other Macs send commands to this one.", owner: false,
            needs: [.fullDiskAccess]
        ),
        .toggle(
            "sharing.printerSharing", .sharing, "Printer Sharing", .recipe(.printerSharing),
            suggest: false, defaultOn: false, rating: .recommended, tags: [.security],
            note: "Lets others on the network print to your printers.", owner: false
        ),
        .toggle(
            "sharing.contentCaching", .sharing, "Content Caching", .recipe(.contentCaching),
            suggest: false, defaultOn: false, rating: .optional, tags: [.privacy],
            note: "Keeps copies of updates and iCloud data for nearby devices, using disk space and announcing your Mac on the network.", owner: false
        ),
        .toggle(
            "sharing.mediaSharing", .sharing, "Media Sharing", .recipe(.mediaSharing),
            suggest: false, defaultOn: false, rating: .recommended, tags: [.privacy],
            note: "Home Sharing, and sharing your Music and TV libraries with guests on the network.", owner: false
        ),
    ]
}
