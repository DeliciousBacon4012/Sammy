# Sammy: what I want

**How to edit this file**

- One feature per line. Delete a line to drop it, add a line to want it.
- Move a line to **Up next** to make it the priority.
- `[ ]` want it · `[~]` built, needs a real check · `[x]` built and confirmed working
- Add or rename sections freely. Nothing else depends on this layout.

## Up next

<!-- Move lines here. Claude works top to bottom. One step, one commit. -->

**O. Organize it the way Apple would**
- [~] O1. Sidebar like System Settings: Settings grouped into Desktop, Input, Privacy & Security, and Apps (each opens to its categories), then a section per kind of tool: Clean Up, Privacy, and Files. Sections and groups remember whether they're open, and a section shows only once it has a tool in it
- [~] O2. Sammy's own Settings window (⌘,), with Apple's tabs: General (open at login, what each row shows, reading again, the Dock badge) and Clean Up (how hard to look for leftovers, Apple's apps, the Put Back list). Files and Privacy tabs arrive with their tools. Every choice kept between launches

**C. Clean Up (Pearcleaner inside Sammy)**
- [x] C1. Applications: every app in a grid or list, with sizes, search, and drag and drop
- [~] C2. Find an app's leftovers (bundle ID, name, team ID, app groups; Strict, Enhanced, Deep), review with sizes, move them to the Trash (admin for system folders), and put them back
- [~] C3. Orphaned files: leftovers of apps already deleted
- [~] C4. Watch the Trash: offer to clean up when an app is trashed
- [~] C5. Developer and cache cleanup: Xcode DerivedData, old simulators, npm, pip, and Homebrew caches
- [~] C6. Installer receipts (.pkg) and plug-ins (audio, QuickLook, screen savers, Safari extensions)

**D. Menu bar and spoofing**
- [~] D1. Sammy's menu bar icon, using my Sammy-MenuBar icons (the alert one when something waits): what's pending or queued, quick actions, open Sammy. On by default, off in Settings
- [~] D2. MAC address spoofer like LinkLiar: each interface's address, Randomize (realistic vendor or random), Restore Original, Private Wi-Fi Address; an admin password per change
- [~] D3. Hostname spoofer: a random generic name in one click

**E. Privacy tools**
- [~] E1. Wipe traces: the download log, recent items, Finder recents, and the clipboard, now or on a schedule
- [~] E2. Startup items audit: everything that starts on its own, who signed it, when it appeared, and a way to turn it off
- [~] E3. App permissions audit: camera, microphone, screen recording, Accessibility, Full Disk Access, and more, with reset
- [~] E4. Metadata scrubber (in Files, beside Compress): drop files to strip location, device, and author details
- [~] E5. Identity card: everything any app can read about this Mac (serial number, hardware UUID, model, MAC addresses, computer names, my full name), marking which ones Sammy can change. The serial and hardware UUID can't be faked without turning off boot security, so Sammy won't
- [~] E6. Forget old Wi-Fi networks: the saved list is a record of places I've been; show it and forget the ones I pick
- [~] E7. Camera and microphone alerts: a notification when either turns on, naming the app that's using the microphone
- [~] E8. Listening apps: which apps accept connections from the network, and who signed them
- [~] E9. Lock Down button, in the menu bar and on a shortcut: lock the screen, clear the clipboard, turn off Wi-Fi and Bluetooth, eject disks, and quit the apps I pick
- [~] E10. FileVault key gone in standby: a sleeping Mac that goes into standby needs the password again
- [~] E11. Blur faces and private details (emails, phone numbers, addresses) in screenshots, pictures, and videos before sharing
- [~] E12. App inspector: every file an app keeps (Roblox, for example), sorted into Logs, Caches, Preferences, Saved Windows, Crash Reports, Containers, and Data, with sizes; clear one app's logs and caches in one click
- [~] E13. Each app's permissions in one place (camera, microphone, location, screen recording, files, and the rest), in the app inspector too (with E3)
- [~] E14. MAC address on a schedule: a new address at login or every few hours. Each change asks for the password (no background helper), so also point to macOS's own Rotating Private Wi-Fi Address

**S. Security: find malware and say why**
- [~] S1. Suspicious finder: startup items, apps, profiles, and settings checked against fixed rules, each finding naming the rule it broke: not signed or not notarized, signer doesn't match the app's developer, added recently, runs from a hidden folder or /tmp, a script that starts on its own, a configuration profile, proxy, or hosts-file change I didn't make, browser extensions. Like Objective-See's KnockKnock
- [x] S2. Malware scan with Apple's own XProtect rules (498 YARA rules on my Mac, kept updated by Apple), run over any folder on demand by the open-source YARA engine bundled in Sammy. macOS's `xprotect` tool can't scan a file itself
- [x] S3. VirusTotal with my own API key, kept in the Keychain: sends only a file's SHA-256 hash, never the file, and shows how many scanners flag it, through a slow queue (the free key allows 4 a minute, 500 a day). Uploading an unknown file is a separate button that warns first, since uploads are shared with VirusTotal's customers. Off until a key is added
- [x] S4. Verify a download (in Files, beside Compress): drop a file, paste the hash from the download page (SHA-256, SHA-1, or MD5), and see whether it matches, with the signature, notarization, and VirusTotal checks
- [x] S5. Explain a finding in plain words with Apple's on-device model (Foundation Models), when Apple Intelligence is on. The model explains; the fixed rules decide

**G. Storage, iCloud, and updates**
- [x] G1. Disk map: a ring or tile chart of the disk, like DaisyDisk, to click into folders and see what's big and old, and what System Data really is (Time Machine snapshots, caches, space macOS frees by itself). Sees everything with Full Disk Access
- [x] G2. iCloud Drive: everything in it, each app's hidden folder too, with sizes, the oldest and biggest files, duplicates, and what's downloaded or only in iCloud. Remove Download frees the Mac without touching iCloud; deleting goes to iCloud's Recently Deleted for 30 days
- [x] G3. What iCloud syncs: which iCloud services are on, from macOS's own list, with a link to the right page in System Settings
- [x] G4. Old iPhone and iPad backups made on this Mac, with device, date, and size, to remove the ones I pick
- [~] G5. Photos cleanup, with my permission: big videos, screenshots, and duplicates (with F9). Deleting goes to Recently Deleted and frees iCloud space too
- [~] G6. Updater, like Pearcleaner's: updates through each app's Sparkle feed, the App Store, and Homebrew. Before installing, the update must be signed by the same developer as my copy, and notarized. Off until turned on, since each check tells that developer I have the app

**F. Files: Compress and Convert (like Compresto, on Apple's own encoders)**
- [~] F1. Videos: HEVC or H.264 on the Mac's hardware encoder; quality as a segmented choice (Smaller, Balanced, Best), resolution, frame rate, remove audio, MP4 or MOV; before and after sizes, progress, and a queue that runs a few at a time
- [~] F2. Images: HEIC, JPEG, PNG, WebP where macOS can write it, and TIFF; quality, maximum size, and dropping location and camera details
- [~] F3. PDFs (smaller images inside) and GIFs (GIF to video, video to GIF)
- [~] F4. Ways in: drop on the window or the menu bar icon, or Finder's Services menu ("Compress with Sammy"); keep next to the original or replace it (the original goes to the Trash)
- [~] F5. Transcribe and subtitle on device (SpeechAnalyzer): a text file or .srt subtitles beside a video or recording
- [~] F6. Translate on device: subtitles, and the text in pictures
- [x] F7. Make scans searchable: Vision reads the text, tables included, and adds an invisible text layer to scanned PDFs
- [x] F8. Cut out the subject: transparent PNGs from photos, many at once, like Photos' Copy Subject
- [x] F9. Find near-duplicate photos (Vision's feature prints), not only exact copies
- [ ] F10. Photos to a 3D model with Object Capture (.usdz)
- [ ] F11. Summarize a PDF or name files by what's in them, with Apple Intelligence's on-device model
- [ ] F12. Text to speech: an audio file from text, in any system voice or my Personal Voice
- [ ] F13. Small extras: save just a video's audio, read QR codes and barcodes in pictures

**Then**
- [~] Ask Sammy: on-device Apple Intelligence search, like "make the Dock faster", that picks the settings to change
- [~] The status bar (FileVault, SIP, Gatekeeper, firewall, Full Disk Access, account type)
- [~] Set Up This Mac: save my setup to a file and load it on a fresh Mac, from its own page and from Welcome
- [ ] Release Sammy 1.1

**Suggested by Claude (delete a line to drop it)**
- [~] Encrypted DNS: install a DNS-over-HTTPS profile (Quad9 or Cloudflare; Mullvad shut its servers down in November 2026) through System Settings' own profile window
- [~] Clipboard guard: clear anything copied from a password manager after a minute (with E1)
- [ ] Watch a folder: compress anything new that lands in it, like Compresto's watch folders (with F4)
- [ ] Trim a video before compressing it (with F1)
- [~] More traces for E1: shell history (~/.zsh_history), Quick Look's thumbnail cache, and crash reports
- [ ] Apps' saved windows as a trace (with E1)
- [ ] Time zone spoofer: pick the time zone websites and apps see, and put the real one back
- [ ] Quiet DHCP: stop telling every network this Mac's name, and use a random DHCP client ID
- [ ] Hidden networks warning (with E6): a saved hidden network makes the Mac call out its name everywhere it goes
- [ ] Location: which apps can see it and when they last asked, and Location Services off in one click. Real location spoofing isn't possible: macOS has no way to feed apps a made-up place outside Xcode
- [ ] Author name: the name apps stamp into documents you make (Pages, Office, PDFs), shown and changeable
- [ ] Hardware fingerprint note (with E5): apps can still read the built-in MAC address and hardware UUID after spoofing, and Sammy says so

**Built, waiting for a real check**
- [~] A1. Clear rows: "Recommended: Off" always beside the switch (the switch shows the Mac's state), and a one-click Use Recommended
- [~] A2. Compatibility audit: settings this macOS ignores are hidden, and a change that doesn't stick says so
- [~] B1. Wi-Fi and network: AirPlay Receiver, Screen Sharing, File Sharing, Remote Apple Events, Printer Sharing, Content Caching, and Media Sharing off, firewall block-all, automatic time zone off, and Private Wi-Fi Address as a guide to Wi-Fi settings (scripts can't change it since macOS 15.6)
- [~] B2. Sleep: Power Nap off, network connections off while asleep
- [~] B3. Apple data sharing: Help Apple improve Search, Photos Enhanced Visual Search, crash report dialogs, Siri while locked
- [~] B4. Safari privacy, in Safari's container, plus privacy-preserving ad measurement and the fraudulent-website warning
- [~] B5. Login and lock screen: password hints off, automatic login off, notification previews as a guide
- [~] B6. Hidden tweaks: Tahoe's menu icons, menu bar spacing, mouse acceleration, Dock magnification, spring-loading, and single-app mode, Mission Control speed, tiling, F-keys

Not planned: FFmpeg or any other bundled encoder (Apple's own handle it), stripping architectures or languages out of apps (breaks code signatures), signing into iCloud.com to read iCloud's own storage (iCloud backups, Messages): Apple gives apps no way to read it, and the web way needs my Apple ID password on private endpoints; a background root helper (needs a paid Developer ID; spoofing asks for the password instead).

## Rules for Claude

- Look and feel: native Apple Liquid Glass everywhere, never faked. No old-style controls.
- Shape: capsules everywhere, not rectangles.
- Motion: real physics-based Apple animations, never linear or keyframe-looking.
- Speed: snappy and lightweight. No lag, no crashes.
- Settings: if it can be a preference, make it customizable, and keep it through restarts and macOS updates.
- Design: follow Apple's Human Interface Guidelines. Logical, intuitive, clean, not slop.
- Inspiration: O&O ShutUp10's long list of switches with a colored rating on each, my own setup script, Pearcleaner (on hold since late 2025), LinkLiar, and Compresto. Learn from them, never copy code (CompressO is AGPL, Pearcleaner has the Commons Clause).
- Organization: logically arranged like Apple's own apps, never jam-packed. Apple's own controls (segmented pickers, Liquid Glass, Apple Intelligence through Foundation Models), nothing imitated.
- Testing: run the real app and click through it, but never change my Mac's settings while doing it.
- Usage limits: at about 98% of the 5-hour or weekly limit, finish the current step, record a checkpoint, and pause until I say "Continue".

## The list

- [~] Every setting from setup.macos.sh: Dock, Windows and Spaces, Finder, TextEdit, Keyboard, Trackpad, Screenshots, Menu Bar, Privacy, Security, Safari, Terminal, Activity Monitor, other apps, Sound, removing Apple apps, and risky ones
- [~] More settings researched on top: no-brainers most people change, privacy and telemetry, and hidden ones only Terminal can change
- [~] Each setting has a plain-English title and a note on what it does and what you give up
- [~] Each setting is rated Recommended, Optional, or Risky, in green, orange, and red, like ShutUp10
- [~] Each setting is tagged (Convenience, Speed, Looks, Declutter, Privacy, Opsec, Security, Hidden, Developer, Frees Space), and the Filter menu picks several at once, like Billy's Library
- [~] Search by name, note, tag, and the setting's key
- [~] Each row shows what my Mac is set to now, and marks settings I've changed from macOS's default

## Applying

- [~] Most settings apply the moment I flip them, and restart the Dock, Finder, or menu bar when needed
- [~] Settings that can break things wait in a restart queue; Restart and Apply applies them and restarts the Mac so everything comes up fresh
- [~] Settings that only work after logging out say so (an icon on the row)
- [~] Undo any change, one at a time or all of them, even after quitting Sammy
- [~] Admin changes ask once, in the standard macOS password dialog, for the admin account's name and password (I use a Standard account)
- [~] Settings that need Full Disk Access (Safari, a few others) explain how to grant it

## Profiles

- [~] Save my choices as a profile file, and apply a profile on a fresh Mac, with the list shown first
- [~] Apply all Recommended in one step, with the list shown first
