# Architecture

Sammy is a SwiftUI app with AppKit where SwiftUI falls short. Swift 6, main-actor by default. The only third-party code is YARA (vendored, for the malware scan) and Sparkle (a Swift package, for updates).

```
Sammy/
  App/         The app entry and window setup
  Features/    Screens, one folder each
  Models/      The settings catalog and value types
  Services/    Reading and writing settings, running commands, the undo history
  Support/     Design constants, logging, small helpers
SammyTests/    Unit tests, with fakes for preferences and commands
```

## Catalog

`Models/Setting.swift` describes one setting: a stable ID (profiles and the undo history use it), category, title, note, rating, tags, control (switch, choice, number, text, or one-time action), the suggested value, whether the owner's setup script made the change, what it needs (Full Disk Access, a logout, the login password, or "can't be undone"), the apps to relaunch, and whether it waits for the restart queue.

`Models/Storage.swift` says where it lives: one preferences key (for the user, this Mac only, or a system file under /Library/Preferences, which needs admin), or a `Recipe` for settings that span several keys or need a command, like the firewall or DNS. Admin rights follow from the storage, never from a flag.

`Models/Catalog/` holds the settings themselves, one file per area, in list order, grouped by `Category`. `CatalogTests` checks that IDs are unique, every suggestion fits its control, risky settings wait for a restart, and Safari's settings ask for Full Disk Access.

## Reading

`Services/SettingsReader` reads what every setting is set to, all at once, and never writes. A `Reading` is the current value in its stored form (compare with a switch's "on" value through `Setting.isOn`), marked as macOS's own when nothing was set; or an action's done-ness; or unknown, for example when Safari's settings need Full Disk Access.

- `SystemPreferences` reads user and per-host preferences through CFPreferences, and system preferences straight from their files, which any user can read.
- `ProcessRunner` runs the status checks (firewall, Gatekeeper, `pmset`, DNS, `nvram`, the screen lock, SSH, the computer name). `Tool` lists the only programs Sammy runs, by full path, with argument lists and no shell. Their output is parsed by small functions tested against what macOS really prints.
- Every catalog switch stored in preferences carries macOS's own value (`macDefault`), so a key that was never written still shows the right way.
- Tests use `FakePreferences`, `FakeCommands`, and `FakeFiles`. `-SammyDebugDumpReadings <path>` writes a debug build's readings to a file, for checking against `defaults read`.

## The list window

`Features/Settings/SettingsWindow` is a split view: categories in the sidebar, with counts, and the long list beside them. `SettingsModel` holds the readings, reads again on ⌘R and whenever Sammy comes to the front, and applies the search and the Filter menu. Search matches every word against the title, note, category, rating, tags, and the preferences key itself. Filters (show all, changed from the macOS default, or not as suggested; ratings; tags, where ticking several shows settings with any of them) are kept between launches. Each `SettingRow` shows the title, a dot when it differs from macOS's default, the note, the rating badge, tags, requirement icons, the current value, and always Sammy's `Recommendation` beneath it: checked when the Mac matches, with a Use button when it doesn't.

## What this macOS supports

A setting with `retired` set is one macOS stopped reading (the clock's format key, the download-warning key); the list hides it, and History can still undo it. Anything else that doesn't work shows itself: `SettingsModel` reads each direct change back once its app has restarted (`verifyDelay`, two seconds), and a value macOS changed back marks the row Not Kept.

## Changing settings

`Services/SettingsApplier` turns a setting and a new value into `Edit`s (set or remove a key, show or hide a folder, make a folder), copies everything it's about to overwrite into `Restore`s first, and puts back what it already did if any edit fails. Recipes write the same keys the owner's script did. It handles every setting that needs no admin password, no login password, and no restart; the rest are locked in the list, with the reason on hover.

- `PreferencesStore` writes through CFPreferences. A `StoredValue` keeps any value exactly as stored (the Dock's apps are a list of dictionaries), so undo puts back what was there, including "not set".
- `HistoryFile` keeps every change and its restores in Application Support, so changes can be undone after quitting. `SettingsModel` undoes a setting's latest change, or all of them newest first, and registers each change with the window's undo manager, so ⌘Z and Redo work.
- `SystemRelauncher` restarts the Dock, Finder, the menu bar, and sharingd with `killall`, once for a burst of changes. Regular apps are never quit for you; a banner offers to reopen them.
- `SammyServices.live(dryRun:)` puts it together. With `-SammyDryRun 1`, `DryRunPreferences` and `DryRunFiles` read the real Mac but keep changes in memory and log them, the history isn't saved, and restarts are only logged. Debug builds in a dry run also take commands from a distributed notification (`DebugCommands`), so a script can drive them without clicks; they're ignored outside a dry run.

## Admin changes

`SettingsApplier.support(for:)` sorts each setting: changed directly, changed as an admin (system preferences files and the firewall, stealth mode, wake for network, SSH, the startup chime, software updates, analytics, the computer name, Gatekeeper, Wi-Fi DNS, and deleting Apple apps), or later (the login password).

- Flipping an admin setting stages it in `SettingsModel.pendingAdmin`; the row shows it as Pending and a bar offers Discard and Apply Changes.
- `adminPlan(for:to:)` turns each into `AdminCommand`s, plain data for a fixed program with checked arguments, and reads the state it replaces first, so the history can undo it (deleting an app can't be undone).
- `AdminScript` builds one shell script for the whole batch: every argument single-quoted, one line per setting, each printing SAMMY_OK or SAMMY_FAIL with its number. `PasswordPromptRunner` runs it with `osascript`'s `do shell script … with administrator privileges`, the standard macOS dialog, which takes an admin's name and password from a Standard account. Cancel keeps the changes pending; a setting whose line fails stays pending with a message.
- Undoing an admin change, or Undo All with admin changes in it, runs the saved inverse commands after one password.
- Several changes at once (Use Recommended now, profiles later) go through `SettingsModel.review`, a `BatchReview` shown by `BatchReviewSheet` with a checkbox per change. `apply(_:undoManager:)` sends each ticked change down the same path a single one takes: direct, admin (one password for the whole batch), or the restart queue.
- `Profile` (Models) is a saved setup: setting IDs and values as plain JSON. `SettingsModel.currentProfile()` collects every setting that differs from macOS's own value; `openProfile(_:)` reads one and `reviewProfile(_:named:)` turns what it would change into a `BatchReview`. File › Save Profile… and Apply Profile… (`ProfileMenuItems` in SammyApp) set flags the window answers with its save and open panels.
- `SammyServices.checkFullDiskAccess` is asked before every read, so `SettingsReader.hasFullDiskAccess` follows the switch in System Settings; `SettingsModel.needingFullDiskAccess` drives the note above the list.
- The status bar under the list asks `SettingsModel.status(of:)` for each `StatusItem`: FileVault, SIP, and the account type come from `SettingsReader.readSystemStatus()` (`fdesetup status`, `csrutil status`, and the admin group, read beside every settings read); Gatekeeper and the firewall from their settings' readings; Full Disk Access from the reader. `reveal(_:)` is Show in List: it selects the setting's category, clears the filters, and searches for the setting's title. Scrolling to the row didn't work: on the Mac a `List` scrolls only until a row shows, ignoring the anchor and the bars at the bottom, so the row ended up under them.
- A text setting of kind `.message` (the lock screen message) may be empty: `storedForm` trims it and caps it at one line of 300 characters, and `adminPlan` turns an empty one into a removed key, as System Settings does.
- In a dry run, `DryRunAdminRunner` logs the prompt and script instead of running them.

## The restart queue

Settings marked `waitsForRestart` (the Risky ones and DNS) don't apply when flipped: they join `SettingsModel.restartQueue`, the row shows Waits for Restart, the Dock icon shows the count, and a bar offers Restart and Apply. After a confirmation that names them, `restartAndApply` runs the admin ones after one password, applies the rest, and asks `LoginWindowRestarter` to restart: an Apple event (`kAERestart`) to loginwindow, the same as the Apple menu's Restart, so apps can save or stop it. A refused password or any failed change means no restart; if macOS doesn't take the request, Sammy says to restart from the Apple menu. The Apple Events entitlement and `NSAppleEventsUsageDescription` let a hardened app send it. In a dry run, `DryRunRestarter` only logs.

## Apps

`AppScanner` (Models/AppInfo) finds app bundles and measures folders; it's plain and nonisolated, so `AppsModel` calls it from `@concurrent` functions. `AppsModel` keeps the list, the sizes by URL, search, sort, layout, and the selection, and rescans whenever Sammy comes to the front once Apps has been opened. The sidebar's settings are grouped by `CategoryGroup` (Models/Category), shown as disclosure groups; `SidebarItem.group` lists a group's categories together. Tools sit in their own sections (Clean Up now; Privacy and Files as their tools arrive). `SettingsModel.SidebarItem.apps` picks `AppsView` as the detail; each detail brings its own search field and toolbar. The inspector lists the selected app's leftovers grouped by kind (`AppsModel.leftoverGroups`); Clear Logs and Caches moves `AppsModel.clearable` (caches, logs, crash reports, saved state, and temporary files that need no password) through the same `moveToTrash`. `AppsView` also takes the `PermissionsModel`, and `AppPermissionsSection` shows `grants(for:)` the selected bundle ID.

`LeftoverFinder` (Models/Leftover) matches file names in `LeftoverLocation.standard()` against an `AppIdentity` (bundle IDs, app groups, team ID, name), never reading what's inside. Removal goes through `Trashing` (`FileManager.trashItem`, or logging in a dry run) and, for what the user can't move, `AdminCommand.moveToTrash` in one admin batch; `AppsModel.isSafeToMove` keeps anything outside the searched folders out of it. Each Move to Trash is a `Removal` in Removals.json beside History.json, which Put Back reverses (`AdminCommand.putBack` for admin items, restoring the owner).

Orphaned Files (`Features/Orphans`) shares all of that: `OrphansModel` asks `AppsModel` for every installed app's `AppIdentity` (`installedIdentities()`), searches the same `locations` with `OrphanFinder` (Models/Orphan), and moves through `AppsModel.moveToTrash(_:label:prompt:)`, so Put Back, the admin batch, and its safety check are the same code. `OrphanFinder` takes `isKnownApp` (Launch Services in the app, a fake in tests). `OrphansModel` also watches the app folders through `AppWatching` (`AppWatcher`, FSEvents on the main queue, debounced). It reads every app's identity up front with `AppsModel.identities(of:)`, which remembers them, so `OrphanFinder.departures` can name what left and `OrphanFinder.merge` can find a departed app's files by name with `LeftoverFinder`. `Departure`s live in UserDefaults; `LeftoverNotifying` posts the notice (`LiveNotifier` through UserNotifications, `DryRunNotifier` logs), and `AppDelegate`, the notification center's delegate, opens Orphaned Files when it's clicked. `LeftoverRow`, `RemovedList`, and `SizeText` (Features/Apps/CleanUpRows) are shared by both screens, and `Measuring` (Services) measures a few items at a time for both.

Developer Files (`Features/DeveloperFiles`) works the same way. `DeveloperFiles` (Models) holds the folder catalog under the user's home and reads simctl's JSON into `DeveloperItem`s. `DeveloperFilesModel` runs `Tool.simctl` through a `CommandRunning` (a fake in tests, none on a Mac without Xcode), measures with `Measuring`, and moves through `AppsModel.moveToTrash` as `.caches` leftovers. `LeftoverRow` takes an optional title and detail for rows known by what they hold.

Plug-ins (`Features/Plugins`) is the same shape: `PluginFinder` (Models/Plugin) reads the plug-in folders of a home and a system Library (both injectable for tests) and parses `pluginkit` for Safari extensions, and `PluginsModel` moves through `moveToTrash(_:label:prompt:safeFolders:)` with the system plug-in folders as the only extra places an administrator may move from. Installer Packages (`Features/Packages`) reads receipts with `PackageFinder` (Models/InstallerPackage), runs `Tool.pkgutil --files` through a `CommandRunning`, and `PackageFinder.owned` decides what can go, against a root folder that tests replace with a temporary one. `PackagesModel` moves each row's own folder as the administrator's only safe folder, and a receipt as its .plist and .bom together.

Network Identity (`Features/Network`) reads ports with `NetworkInterfaces` (Models/NetworkInterface) through `CommandRunning` (`networksetup`, `ifconfig`), makes addresses with `MACAddress`, and changes them with `AdminCommand.macAddress`, whose last invocation reads the address back as root. `NetworkIdentityModel` takes its own `AdminRunning` (the dry-run one in a dry run, which keeps addresses in memory), and remembers what it set with the boot time, so a restart forgets it. `AddressSchedule` (Models/NetworkInterface) says when Wi-Fi is due a new address; `NetworkIdentityModel.startSchedule()`, started with the main window like Traces, checks `changeIfDue()` every five minutes and calls `randomize`.

Its names come from `NetworkNamesModel` (owned by `NetworkIdentityModel`, which reads both and allows one change at a time through `isBusy`), with `ComputerNames` and `NetworkNames` in Models/NetworkName, `scutil --get` to read, and `AdminCommand.computerName` plus `.hostName` to change.

System Junk (`Features/SystemJunk`) is the same shape again. `SystemJunk` (Models) finds `JunkItem`s by kind under a home and a system Library (both injectable): app caches, macOS's own caches, logs and crash reports, other apps' system caches and logs, installers in Downloads, device updates, Mail's attachment copies, and preference files that no longer parse. It reads names and dates only. Downloads and Mail's container are read only with Full Disk Access (`readsProtected`), since without it macOS stops the read to ask. `SystemJunkModel` names caches after their apps when the name is unique, measures with `Measuring`, and moves through `moveToTrash` with `/Library/Caches` and `/Library/Logs` as the administrator batch's safe folders. `CleanUpTools` (App) owns the models of the newer Clean Up tools, so they live as long as the app. `LeftoverRow` takes a `note` for an item that starts unticked but can be ticked; `reason` means it can't be moved.

Large & Old Files (`Features/LargeFiles`) walks with `VolumeWalker` through `LargeFiles.find` (Models/LargeFile): `plan` picks the roots and skipped folders for the home folder or the whole disk (`/System/Volumes/Data`), always leaving out hidden files, bundles, iCloud Drive, and cloud storage, and leaving out `FullDiskAccess.guardedFolders` without Full Disk Access so macOS never stops to ask. Files in folders Sammy can't change are dropped; the rest get a kind from their type, the path people know (`shownURL`), and Spotlight's last-opened date. `LargeFilesModel` restarts the walk on a new scope or size, reads the `WalkProgress` four times a second, and moves through `moveToTrash` as `.file` leftovers. `WalkProgressView` is the shared "Looking…" screen with live counts and Stop (⌘.).

Duplicates (`Features/Duplicates`) walks with Large & Old Files' plan minus every Library folder, then narrows in `Duplicates.groups` (Models/Duplicates): same length, one file per inode (hard links aren't copies), a SHA-256 of the first and last 64 KB, then of the whole file, four files at a time, with a `DuplicateProgress` for the page. Each copy carries what moving it frees, its private size from `getattrlist` (`ATTR_CMNEXT_PRIVATESIZE`), which is 0 for an APFS clone. `DuplicatesModel` keeps one copy per group by a rule (oldest, newest, shortest path), ticks the rest, and never moves every copy.

Disk Map's `DiskScanner` keeps its own tree-building walk (a map needs every folder, which `VolumeWalker` doesn't report), now reading the top two levels in parallel, skipping folders by path, and adding to a shared `WalkProgress`. `DiskMapModel.mapWholeDisk` maps `VolumeWalker.startupData` and names it after the startup disk.

Erase Now is `AppsModel.erase`: it deletes one `Removal` from the Trash through `Trashing.erase` (the dry run's Trash only logs), or `AdminCommand.eraseFromTrash` for items moved as root, after `AppsModel.isInTrash` checks each path is inside the Trash folder.

Smart Care (`Features/SmartCare`) owns no scan of its own: `SmartCareModel` holds the System Junk, Suspicious Items, Orphaned Files, Large & Old Files, Duplicates, and Maintenance models, starts their finds together, and reads each card's result from them, so a page and its card always agree. `CleanUpTools` builds it; `SammyApp` opens on it.

Maintenance (`Features/Maintenance`) runs `MaintenanceTask`s (Models/Maintenance): the four that need the administrator password go through `AdminCommand.maintenance` as one `AdminRunning` call, so one password covers them; Rebuild Launch Services and Verify Startup Disk run as the user through `CommandRunning`. `MaintenanceModel` keeps each task's outcome and its last-run date in the defaults; dry runs use `DryRunAdminRunner` and don't run the others.

`VolumeWalker` (Services) is the fast walk the whole-disk tools share: several folders listed at once from a shared queue, each walk on one volume, symlinks never followed, only sizes and dates read, files reported in batches with a `WalkProgress` tally and a `StopFlag`. Walking `/System/Volumes/Data` counts the startup disk once; `shownURL` turns its paths back into the firmlinked ones people know.

Every Clean Up list but Applications is built from `CleanUpHeader`, `CleanUpBar`, and `.cleanUpToolbar` (Features/Apps/CleanUpRows).

## Sammy's own settings

`Features/MenuBar` holds the menu bar scene's pieces: `MenuBarIcon` draws the owner's icons from `Resources/Assets.xcassets` (the plain face is a template; the badged one paints the face in the label color at draw time and keeps the badge's color), `MenuBarLabel` picks one from `SettingsModel.waitingCount`, and `MenuBarPanel` is the window-style panel. It reads only `SettingsModel`'s menu bar summaries (`waitingCount`, `latestUndoable`, `notSuggestedCount`, `showNotSuggested()`) and its existing actions. `MenuBarExtra(isInserted:)` is bound through a binding that writes only real changes, because the status item reports its visibility on every update and an `@AppStorage` write would start another. `AppDelegate` keeps Sammy running after its window closes while the icon shows.

`App/Updater` is Sammy's own updates through Sparkle's standard controller and windows: Sammy › Check for Updates… and the Settings › Updates tab. `SUFeedURL` is `appcast.xml` on main, and `SUPublicEDKey` means an update installs only if its DMG was signed with Sammy's private key (in the owner's login Keychain, account "sammy"). Dry runs and the tests never start it, since they'd reach the real feed; `-SammyDebugFeed <url>` in a dry run points it at a local appcast. Releases are signed ad hoc, so `Config/Sammy.entitlements` turns off library validation, or the hardened runtime would refuse Sparkle.framework. `scripts/release.sh` builds, checks, and signs a release and prints its appcast item.

`Features/AppSettings` holds the Settings scene (`AppSettingsView`, one tab per area), the preference keys (`AppPreference`), and `LoginItem` over `SMAppService.mainApp` (`DryRunLoginItem` in a dry run). Row display options reach `SettingRow` through the `rowDisplay` environment value, set once by the list. Preferences a model acts on, like leftovers' strictness or showing Apple's apps, live in that model so the window and the Settings tab share one value.

## Files

Compress's video encoder is `VideoCompressor` (Services), a nonisolated `@concurrent` function that takes a source, a destination that mustn't exist, `VideoSettings` (Models/VideoSettings, with the size, frame rate, and bit rate math in `VideoMath`), and a progress callback. It uses `AVAssetReader.outputProvider(for:)` and `AVAssetWriter.inputReceiver(for:)`, which add the outputs and inputs themselves: calling `add` as well throws. Video and sound are copied side by side with `async let`, since the writer interleaves them.

`ImageCompressor` (Services) does the same for pictures with `CGImageDestinationAddImageFromSource`, which scales (`kCGImageDestinationImageMaxPixelSize`, gain map included) and removes any property given as null, nested ones too. `ImageSettings` and `ImageMath` (Models/ImageSettings) pick the format and the copy's extension.

`PDFCompressor` (Services) passes a `QuartzFilter` built from `PDFMath.filterProperties` (Models/PDFSettings) to `PDFDocument.write(to:withOptions:)` under the "QuartzFilter" key, the same filter format as /System/Library/Filters/Reduce File Size.qfilter.

`GIFConverter` (Services) turns GIFs into videos, videos into GIFs, and GIFs into smaller GIFs, picked by the source's and the destination's extensions: ImageIO reads and writes GIFs, `AVAssetImageGenerator` takes a video's frames, and `AVAssetWriter` with a pixel buffer adaptor writes video. `GIFSettings` and `GIFMath` (Models/GIFSettings) hold the options and the timing: which frames to keep at a frame rate, and delays rounded to the hundredths a GIF stores. Making GIFs is a choice of the video Format, so the Format picker sets both `VideoSettings.codec` and `GIFSettings.makesGIFs`; `CompressModel.converts(_:)` says which jobs change format, and those skip the Already Small rule.

Files come in through `AppDelegate`: `application(_:open:)` for the Dock icon and Open With, and `compressFiles(_:userData:error:)` as the services provider for "Compress with Sammy". Both are declared in `Config/Info.plist`, which Xcode merges into the generated Info.plist (`CFBundleDocumentTypes` with an Alternate rank, and `NSServices`). Files that arrive before the window sets `appDelegate.compress` wait in `pendingFiles`. Files dropped on the menu bar icon come through `MenuBarDrop` (Features/MenuBar), which `SammyApp` attaches once the icon is up (it retries for a few seconds, since SwiftUI builds the icon over several passes).

`CompressModel` (Features/Compress) keeps the list of `CompressJob`s (each a video, image, PDF, or GIF, by `CompressModel.kind(of:)`) and both kinds of options, runs `parallel` jobs at once through a `MediaCompressing` (one `compress` per kind of settings; a fake in tests), and reserves each destination so two jobs never pick the same name. With `replacesOriginals`, a finished copy is moved into its original's place after its `Trashing` (`LiveTrash`; `FolderTrash.dryRun`, a temporary folder, in a dry run; `FakeTrash` in tests) takes the original. `MediaDetails.loadVideo`, `.loadImage`, `.loadPDF`, and `.loadGIF` read a row's size, length, and thumbnail off the main thread. `CompressView` shows the list, the options in an inspector, and the bar.

## Glass

Bottom bars float on Liquid Glass with Apple's own APIs, like Billy: a `GlassEffectContainer` holding a `GlassSummary` capsule (Features/Apps/CleanUpRows) and `.glass` or `.glassProminent` buttons, placed with `.safeAreaBar(edge: .bottom)` so content scrolls under it with the system's edge effect. Buttons that come and go in the bar morph with `glassEffectID`. Choices of a few words use `LabeledSegmentedPicker` (Support), the native segmented picker, with no glass added on top; longer lists stay menus. `Badge` (Support) is the shared status capsule.

## Privacy

`TraceWiper` (Services) counts and clears each `Trace` (Models/Trace): the download log through SQLite3 directly, Finder's lists through the shared `PreferencesStore` and `AppRelaunching`, and the clipboard through a closure that runs on the main actor. It runs off the main thread (`@concurrent`).
`StartupItemsReader` (Services) parses `sfltool dumpbtm` into `StartupItem`s (Models/StartupItem), by each record's type bits (0x4 login item, 0x8 agent, 0x10 daemon, 0x10000 the older plist kind) and disposition. Paths in the dump are full, relative to the parent app, or under "/Users/<uid>", which stands for the home folder.

`TracesModel` (Features/Traces) keeps the counts, the checked traces, the `WipeSchedule`, and the last wipe, and runs its own schedule loop (`startSchedule`, from the main window's first `.task`), so it keeps going after the window closes. `TracesView` is the screen.

`MacIdentity` (Models) reads what any app can learn about the Mac from the I/O Registry; `NetworkIdentityModel` keeps it as `mac` for the This Mac section.

`WiFiNetworks` (Services) reads the saved Wi-Fi networks and forgets them through `AdminCommand.forgetWiFi`; `WiFiNetworksModel` and `WiFiNetworksView` (Features/WiFi) are Privacy › Wi-Fi Networks.

`MediaDevices` (Services) reads whether a camera is on and which programs use a microphone; `MediaAlertsModel` (Features/MediaAlerts) checks it every two seconds from the main window's first `.task` (`startWatching`), keeps the events, and notifies through `MediaNotifying` (`LiveNotifier`, or `DryRunNotifier` in a dry run).

`SuspicionRule` and `SuspicionRules` (Models/Suspicion) are the suspicious finder's fixed rules as plain functions; `SuspiciousFinder` (Services) gathers startup items (through `StartupItemsReader`), apps (`AppScanner`), browser extensions (`BrowserExtensionReader`, Services/BrowserExtensions), profiles, proxies, and the hosts file, with `CodeSigner` and `Notarization` for signatures. `SuspiciousModel` and `SuspiciousView` (Features/Suspicious) are Security › Suspicious Items.

`YARARules` (Services/YARA) compiles rule text with the YARA engine and scans one file; Swift reaches YARA through the `CYARA` module (Vendor/YARA/CYARA: a module map and a header with three small inline helpers for YARA's macros). YARA's own C files are in Vendor/YARA/libyara, copied unchanged from tag v4.6.0 with only the parts Sammy builds (no process scanning, no OpenSSL; the hash module uses CommonCrypto). The Sammy target compiles them with the defines in `OTHER_CFLAGS` and with C warnings off (`GCC_WARN_INHIBIT_ALL_WARNINGS`, which affects only C; Sammy has no other C code). `XProtectRules` finds Apple's rules and `MalwareScanner` walks folders and scans on GCD threads, reporting through an `AsyncStream`. `MalwareScanModel` and `MalwareScanView` (Features/MalwareScan) are Security › Malware Scan. To update YARA, copy the same files from a newer tag and run the tests.

`VirusTotalClient` (Services/VirusTotal) looks a SHA-256 up and uploads a file through `HTTPFetching` (`LiveFetcher`, an ephemeral session, or `DryRunFetcher`); `KeychainKeyStore` keeps the key (`MemoryKeyStore` in tests and dry runs) and `VirusTotalAllowance` spaces requests. `VirusTotalModel` (Features/VirusTotal) runs lookups and uploads one at a time and keeps each row's answer by the file's plain path; `VirusTotalCapsule`, `VirusTotalMenuItems`, and `virusTotalUploadDialog` (VirusTotalRowItems) put it on any row, today in Suspicious Items and Malware Scan.

`DownloadVerifier` (Services) compares a pasted fingerprint with `FileHasher.hashes` and reads a download's `DownloadSignature`: code signature and notarization for code, `pkgutil --check-signature` for installer packages. `VerifyModel` (Features/Verify) holds one file for the Verify Download screen and reads its fingerprints and signature with `@concurrent` helpers. `FindingExplainer` (Services) turns a finding into a facts-only prompt for Apple's on-device model; `OnDeviceExplainer` runs it behind the `Explaining` protocol, so tests use a fake. `ExplainModel` (Features/Explain) keeps each finding's explanation for the rows' `ExplanationText` and `ExplainMenuItem`. `DiskScanner` (Services) walks a folder into a `DiskItem` tree of allocated sizes for the disk map. `DiskMapModel` and `DiskMapView` (Features/DiskMap) show it as a ring and a list. `SystemDataReader` (Services) reads the volume's free and purgeable space, local snapshots (`tmutil`), and the size of each System Data folder for the map's inspector. `ICloudDriveReader` (Services) reads iCloud Drive's containers and files, with a status reader that tests replace. `ICloudDriveModel` (Features/ICloud) removes downloads and downloads through `ICloudFileActing` (`evictUbiquitousItem`, `startDownloadingUbiquitousItem`). `DeviceBackupReader` (Services) lists Finder's device backups for `DeviceBackupsModel` (Features/Backups). `ICloudSyncingGuide` (Features/ICloud) is a guide row at the end of the Privacy settings on what iCloud syncs and how it's encrypted, with a link to iCloud in System Settings; it reads nothing from the Mac. `ICloudDriveModel`'s Free Up Space lists files on this Mac not opened for a chosen time and removes the ticked downloads through the same `ICloudFileActing`. `PhotoLibrary` (Services) is the Photos library behind a protocol: `LivePhotoLibrary` uses PhotoKit, and `FolderPhotoLibrary` stands in with a folder of files for tests and dry runs. `PhotoDuplicates` finds exact copies by size, dimensions, and SHA-256. `PhotosCleanupModel` and `PhotosCleanupView` (Features/Photos) show the grid, selection, and delete. `Updates` (Services) holds `Appcast` (Sparkle feed parsing), `Version` (Sparkle's version order), `SparkleApp` (apps with a feed), and `FeedFetching` (`LiveFeedFetcher`, ephemeral and https only; `FolderFeedFetcher` for tests and dry runs). `UpdateInstaller` (Services) downloads through `UpdateDownloading` (`LiveUpdateDownloader`, ephemeral and https only; `FolderDownloader` for tests and dry runs), checks, and swaps an app. `UpdateVerifier` (Services) holds the checks an update must pass (EdDSA, strict signature, notarization, same Team ID and bundle ID, newer version) and unpacks zips and disk images. `AppStoreLookup` (Services) finds App Store apps by their receipt and reads Apple's lookup service. `Homebrew` (Services) runs `brew outdated --cask` with auto-update and analytics off and reads its JSON. `UpdatesModel` and `UpdatesView` (Features/Updates) hold the off-by-default switch and the results.

`Appcast`, `Version`, and `SparkleApp` (Services/Updates) read Sparkle feeds and the apps that name one; `FeedFetching` asks for them (`LiveFeedFetcher`, an ephemeral https-only session, or `FolderFeedFetcher` in dry runs). `AppStoreLookup` (Services) asks Apple's lookup service about each `StoreApp`, and `Homebrew` (Services) lists outdated casks and upgrades one. `UpdateVerifier` (Services) checks a download before anything is replaced: the EdDSA signature against the app's own key, then `UpdateFacts` for the same bundle ID, the same team, a newer version, an intact signature, and notarization. `UpdateInstaller` (Services) installs Sparkle updates and keeps the old copy in the Trash; `Homebrew.upgrade` has Homebrew download a cask, runs the same checks on the app in Homebrew's cache, and only then runs `brew upgrade --cask`. `UpdatesModel` and `UpdatesView` (Features/Updates) are Clean Up › App Updates.

`Transcriber` (Services) holds `Transcript` (phrases of `TimedText` words), `Subtitles` (SubRip cues), `Transcribing` (`LiveTranscriber` on `SpeechAnalyzer` and `SpeechTranscriber`, or `FakeTranscriber`), and `SpeechModels` (`LiveSpeechModels` on `AssetInventory`, or `FakeSpeechModels`). `TranscribeModel` and `TranscribeView` (Features/Transcribe) are Files › Transcribe.

`Translator` (Services) holds `SubRip` (reading and writing subtitles), `Translating` (`LiveTranslator` around the `TranslationSession` that `.translationTask` hands `TranslateView`, or `FakeTranslator`), and `TranslationLanguages`. `PictureText` (Services) reads the lines in a picture with Vision and draws translations over them. `TranslateModel` and `TranslateView` (Features/Translate) are Files › Translate.

`SearchablePDF` (Services) writes a copy of a PDF with Vision's text laid invisibly over its scanned pages. `SearchableModel` and `SearchableView` (Features/Searchable) are Files › Make Searchable.

`PhotoSimilarity` (Services) groups photos that look alike by Vision feature prints, comparing only photos taken close together; `PhotosCleanupModel` shows them as the Similar tab.

`VisionRetry` (Services) runs every Vision request: three quick tries, then the same requests on the CPU, since the Neural Engine refuses while macOS's own photo analysis uses it.

`SubjectCutter` (Services) writes a transparent PNG of a photo's subject with Vision's foreground mask. `CutOutModel` and `CutOutView` (Features/CutOut) are Files › Cut Out Subject.

`ListeningAppsReader` (Services) finds programs waiting for connections with lsof and netstat; `CodeSigner` says who signed a file. `ListeningAppsModel` and `ListeningAppsView` (Features/Listening) are Privacy › Listening Apps.

`LockDownModel` (Features/LockDown) runs `LockDownStep`s through `LockDownActing` (`LiveLockDown`, or `DryRunLockDown` in a dry run); `LockDownView` is Privacy › Lock Down, and `MenuBarPanel` has its button. `CarbonShortcut` (Services/GlobalShortcut) registers its `GlobalShortcutChoice` as a Carbon hot key.

`StartupSwitch` (Services) turns a plist agent or daemon off or on with `launchctl`: agents directly in `gui/<uid>`, daemons through `AdminRunning` as `AdminCommand.launchDaemon`. `StartupItem.canSwitch` says which items it takes.

`PermissionsReader` (Services) reads `Permission`s and `PermissionGrant`s (Models/Permission) from both TCC databases through SQLite3, read-only; `PermissionReset` runs `tccutil`. `PermissionsModel` (Features/Permissions) finds each app by bundle ID off the main thread for names and icons; `PermissionsView` shows it by permission.

`MetadataScrubber` (Services) writes clean copies of files; `PrivateDetails` is the list of ImageIO keys that give away place, device, or person, shared with `ImageCompressor`. `ScrubModel` (Features/Scrub) runs the files one at a time and replaces originals through `CompressModel.replace`; `ScrubView` is the Remove Details screen. The same model and screen in `.blur` mode are Files › Blur Details, through `DetailBlurrer` (Services), which finds faces and private text with Vision and covers them with Core Image.

`StartupItemsModel` (Features/Startup) holds the list, shares one read between callers, and turns items off and on (a dry run keeps the change in the list until the next read); `StartupItemsView` shows it by kind, with `StartupItemRow` for each item.

## The plan

The rest isn't built yet; docs/STATUS.md says what is.

