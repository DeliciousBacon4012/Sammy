# Sammy: what I want

**How to edit this file**

- One feature per line. Delete a line to drop it, add a line to want it.
- Move a line to **Up next** to make it the priority.
- `[ ]` want it · `[~]` built, needs a real check · `[x]` built and confirmed working
- Add or rename sections freely. Nothing else depends on this layout.

## Up next

<!-- Move lines here. Claude works top to bottom. One step, one commit. -->

**A. Fix what's there**
- [~] A1. Clear rows: "Recommended: Off" always beside the switch (the switch shows the Mac's state), and a one-click Use Recommended
- [~] A2. Compatibility audit: check every setting against my macOS; fix or hide what macOS ignores, and say so when a change didn't take

**B. Deeper settings**
- [~] B1. Wi-Fi and network: AirPlay Receiver off, Screen Sharing, File Sharing, Remote Apple Events, Printer Sharing, Content Caching, and Media Sharing off, firewall block-all, automatic time zone off, and Private Wi-Fi Address as a guide to Wi-Fi settings (scripts can't change it since macOS 15.6). Left out: per-network Limit IP Address Tracking, firewall logging (gone from macOS 27's tool), Remote Management and Internet Sharing (their state can't be read reliably)
- [~] B2. Sleep: Power Nap off, network connections off while asleep. Left out: dropping the FileVault key on standby, which Apple silicon Macs don't offer
- [~] B3. Apple data sharing: Help Apple improve Search, Photos Enhanced Visual Search, crash report dialogs, Siri while locked
- [~] B4. Safari privacy: every Safari setting now goes to Safari's container, plus privacy-preserving ad measurement and the fraudulent-website warning. Left out until their keys are confirmed: hide IP from trackers, fingerprinting protection everywhere, Check for Apple Pay, and Mail's privacy settings
- [~] B5. Login and lock screen: password hints off, automatic login off, and notification previews as a guide to Notifications settings (its key isn't readable)
- [~] B6. Hidden tweaks: Tahoe's icons in menus, menu bar icon spacing and padding, mouse acceleration, Dock magnification, spring-loading, and single-app mode, Mission Control speed, tiling by edge drag and top drag, F-keys as standard keys. Screenshot names are left to Billy

**C. Apps (Pearcleaner inside Sammy)**
- [ ] C1. An Apps section: every app in a list or grid, with sizes, search, and drag and drop
- [ ] C2. Find an app's leftovers (bundle ID, name, team ID, app groups; three strictness levels), review with sizes, and move them to the Trash (admin for system folders)
- [ ] C3. Orphaned files from apps already deleted
- [ ] C4. Watch the Trash: offer to clean up when an app is trashed
- [ ] C5. Developer and cache cleanup: Xcode DerivedData, old simulators, npm, pip, and Homebrew caches
- [ ] C6. Installer receipts (.pkg) and plugins (audio, QuickLook, screen savers, Safari extensions)

**D. Menu bar and spoofing**
- [ ] D1. Sammy's menu bar icon (a preference): what's pending or queued, quick actions, open Sammy
- [ ] D2. MAC address spoofer like LinkLiar: each interface's address, Randomize (realistic vendor or random), Restore Original, Private Wi-Fi Address; an admin password per change
- [ ] D3. Hostname spoofer: a random generic name in one click

**E. Opsec tools**
- [ ] E1. Wipe traces: the download log, recent items, Finder recents, and the clipboard, now or on a schedule
- [ ] E2. Startup items audit: everything that starts on its own, who signed it, when it appeared, and a way to turn it off
- [ ] E3. App permissions audit: camera, microphone, screen recording, Accessibility, Full Disk Access, and more, with reset
- [ ] E4. Metadata scrubber: drop files to strip location, device, and author details

**Then**
- [ ] The status bar (FileVault, SIP, Gatekeeper, firewall, Full Disk Access, account type)
- [ ] Save my setup as a profile and load it on a fresh Mac
- [ ] Optional: on-device AI search, like "make the Dock faster"
- [ ] Release Sammy 1.1

Not planned: stripping architectures or languages out of apps (breaks code signatures), an app updater, a background root helper (needs a paid Developer ID; spoofing asks for the password instead).

## Rules for Claude

- Look and feel: native Apple Liquid Glass everywhere, never faked. No old-style controls.
- Shape: capsules everywhere, not rectangles.
- Motion: real physics-based Apple animations, never linear or keyframe-looking.
- Speed: snappy and lightweight. No lag, no crashes.
- Settings: if it can be a preference, make it customizable, and keep it through restarts and macOS updates.
- Design: follow Apple's Human Interface Guidelines. Logical, intuitive, clean, not slop.
- Inspiration: O&O ShutUp10's long list of switches with a colored rating on each, my own setup script, Pearcleaner (on hold since late 2025), and LinkLiar.
- Testing: run the real app and click through it, but never change my Mac's settings while doing it.
- Usage limits: at about 98% of the 5-hour or weekly limit, finish the current step, record a checkpoint, and pause until I say "Continue".

## The list

- [~] Every setting from setup.macos.sh: Dock, Windows and Spaces, Finder, TextEdit, Keyboard, Trackpad, Screenshots, Menu Bar, Privacy, Security, Safari, Terminal, Activity Monitor, other apps, Sound, removing Apple apps, and risky ones
- [ ] More settings researched on top: no-brainers most people change, privacy and telemetry, and hidden ones only Terminal can change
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
- [ ] Settings that need Full Disk Access (Safari, a few others) explain how to grant it

## Profiles

- [ ] Save my choices as a profile file, and apply a profile on a fresh Mac, with the list shown first
- [ ] Apply all Recommended in one step, with the list shown first
