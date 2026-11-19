# Status

What's built and how it was checked. Update this instead of writing dated logs.

## Build and tests

- `scripts/check.sh` builds with warnings as errors and runs the tests under the `.dev` bundle ID.

## Built

- The project, matching Billy's setup: Swift 6, main-actor by default, hardened runtime, no sandbox, macOS 26+, signing from `Config/Signing.local.xcconfig`.
- **The app icon:** the owner's layered Icon Composer icon (hood, head, and shades on dark red) in `Resources/sammy_app.icon`, compiled with an `.icns` fallback for older places. No menu bar icon: Sammy is a window you open, change things in, and close.
- **The catalog:** all 135 items from the owner's setup script, in 17 sections, each with a plain-English title, a note, a rating (54 Recommended, 77 Optional, 4 Risky), and tags. Checked by `CatalogTests` and against the script's keys.

- **Reading:** every setting reads its current value without changing anything. `SettingsReaderTests` covers preferences (unset, stored as numbers, inverted, per-host, system files, Full Disk Access) and every command parser, using output macOS really prints. A live read on the owner's Mac matched `defaults read` and the status commands for every setting checked; without Full Disk Access, Safari's 11 settings and the title bar icon read as unknown.

- **The list window:** a sidebar of categories with counts, the long list with each setting's current value, a dot for changes from the macOS default, the rating badge, tags, requirement icons, and the suggestion when it differs. Search and the Filter menu (show, ratings, tags) work and persist; `SettingsModelTests` covers them. Checked in the `.dev` build in light and dark mode and with a filter on, and by reading the accessibility tree: each row reads as title, note, rating, and tags, then the switch by name with its state. The controls only show values for now.

- **Changing settings:** every setting without an admin password, a login password, or the restart queue applies at once, with undo (⌘Z, Redo, the History popover's per-setting Undo and Undo All, kept across launches) and Dock, Finder, and menu bar restarts batched into one. `SettingsApplierTests` covers every recipe's keys, exact undo (including the Dock's app list), rolling back a change that fails partway, refusing locked settings, every supported switch reading back what it wrote, and the real CFPreferences store on a throwaway file. Checked live only in a dry run on the owner's Mac: four changes showed in the list and History, the Guest user change was refused, Undo and Undo All put everything back, the log showed one Dock and one Finder restart for two changes, and the Mac's real values never changed. Not yet checked with real writes: that's for the owner, from Xcode.

- **Admin changes:** admin settings wait as Pending, then apply together after one administrator password, with undo (which asks again). `AdminTests` covers the commands, quoting (a typed name can't break out of its argument), reading back each line's result, the local network name, and every plan's undo; `SettingsModelTests` covers pending, one password per batch, Cancel, a partial failure, and Undo All with admin changes. Checked live only in a dry run: three staged changes showed as Pending with the bar, applying logged one prompt and the script for all three, and the owner's real firewall, Guest user, and computer name never changed. The real password dialog hasn't been seen: it's for the owner, from Xcode. The dialog's title names osascript, which runs it; the prompt text says it's Sammy.

- **The restart queue:** Gatekeeper, DNS (with typed custom servers), Wi-Fi login pages, Bonjour, and the download warning wait as Waits for Restart, with a bar and a Dock badge; Restart and Apply applies them (one password for the admin ones) and asks macOS to restart. `SettingsModelTests` covers queuing, one password and one restart, Cancel (no restart, nothing changed), a failed change (no restart), and a refused restart. Checked live only in a dry run: three queued changes, the log showed one prompt for the two admin ones, the direct one, and "would restart the Mac", and the owner's real Gatekeeper, DNS, download warning, and Bonjour values and boot time didn't change. A real restart hasn't been tried; macOS may ask once whether Sammy can control loginwindow.

- **Recommendations on every row:** "Recommended: Off" under each control, green with a checkmark when the Mac matches, or with a Use button when it doesn't; Use takes the normal path (direct, Pending, or the restart queue). Checked in a dry run in light and dark mode and through the accessibility tree ("Recommended: On, Matches"; "Use the recommended setting, 0.25 s"). `-SammyDebugAppearance light|dark` forces an appearance for screenshots in debug builds, since `-AppleInterfaceStyle` stopped applying.

- **Compatibility on macOS 27.0.1:** the clock's format and the download-warning keys are retired (hidden from the list, still undoable), leaving 133 settings. Every direct change is read back two seconds later and flagged Not Kept if macOS changed it back; tested with a key that silently doesn't stick. Web reports don't settle whether macOS 26+ still reads Control Center's `NSStatusItem Visible` keys, and on macOS 27 Control Center's items aren't in the accessibility tree to check. The owner's first real changes will show which keys this macOS ignores.

- **Network and sharing (B1):** 10 more settings and a Sharing category: AirPlay Receiver, the automatic time zone, firewall block-all, Screen Sharing, File Sharing, Remote Apple Events, Printer Sharing, Content Caching, Media Sharing, and a Private Wi-Fi Address row that opens Wi-Fi settings. Readers use macOS 27's real output (`socketfilterfw --getblockall`, `launchctl print` status 0 or 113, `cupsctl`, `AssetCacheManagerUtil isActivated`); a live read on the owner's Mac matched. Admin steps that may fail (stopping a service that isn't running) are grouped so they don't stop the rest. None of these has been changed for real yet.

- **Sleep (B2):** Power Nap and "Stay connected while asleep" (`pmset` powernap and tcpkeepalive), read from `pmset -g` and matched live. FileVault key eviction (`destroyfvkeyonstandby`) isn't in this Apple silicon Mac's `pmset -g cap`, so it's left out.

- **Apple data sharing (B3):** Help Apple improve Search (`Search Queries Data Sharing Status`), Enhanced Visual Search in Photos (`com.apple.photos.shareddefaults IPXDefaultEnhancedVisualSearchEnabled`, found on the owner's Mac), Siri while locked (`com.apple.Siri LockscreenEnabled`), and the crash-report dialog (`com.apple.CrashReporter DialogType`). They read live; whether macOS 27 honors each when changed shows through Not Kept.

- **Safari (B4):** Safari's settings now read and write its container (`~/Library/Containers/com.apple.Safari/Data/Library/Preferences`), where the CIS benchmark sets them, instead of ~/Library/Preferences, which sandboxed Safari no longer reads. Added privacy-preserving ad measurement (`WebKitPreferences.privateClickMeasurementEnabled`, from the CIS benchmark) and the fraudulent-website warning (`WarnAboutFraudulentWebsites`). Not checked live: it needs Full Disk Access, which the test copy doesn't have. Keys for Mail and the other Safari privacy options weren't confirmed by any trustworthy source, so they're left out rather than guessed.

- **Login and lock screen (B5):** password hints (`RetriesUntilHint`, 3 or 0, from the CIS benchmark), turning off automatic login (removes `autoLoginUser` and /etc/kcpassword; can't be undone), and a notification-previews row that opens Notifications settings. Guide rows are now `Recipe.openSettings(SettingsPane)`. Read live: hints at macOS's default, automatic login already off.

- **Hidden tweaks (B6):** 11 more: Tahoe's menu icons (`NSMenuEnableActionImages`), menu bar icon spacing and padding (per-host `NSStatusItemSpacing`, `NSStatusItemSelectionPadding`), mouse acceleration (a recipe: any `com.apple.mouse.scaling` but -1 is on, so a custom speed isn't read as off), Dock magnification, spring-loading, and single-app mode, Mission Control speed, tiling by edge drag and by top drag, and F-keys as standard keys. All read live at macOS's defaults on the owner's Mac.

## Not built yet

Everything in docs/FEATURES.md.
