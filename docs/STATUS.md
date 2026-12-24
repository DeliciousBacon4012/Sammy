# Status

What's true today. Correct it in place; don't add dated logs. How each feature was built and checked, up to 24 December 2026, is in [history](history/STATUS-2026-12-24.md). How each one works is in [ARCHITECTURE.md](ARCHITECTURE.md).

## Checks

- `scripts/check.sh` builds with warnings as errors and runs all 404 tests under the `.dev` bundle ID, with fake preferences and commands.
- `-SammyDryRun 1` starts a copy that reads everything and changes nothing. A running debug copy takes the commands listed at the top of `App/DebugCommands.swift`, for looking at a screen without clicks. With `-SammyDebugLists <folder>` a dry run keeps its history, waiting changes, and scan results in that folder, so quitting and opening it again can be tried.
- An optimized dry-run copy opens in about 0.4 seconds, holds 51 MB, and uses about 0.1% CPU when idle.

## Seen on screen

Nearly every page, in dry runs, in light and dark: 177 settings in 18 categories, History, Profiles, Smart Care, all of Clean Up, Privacy, Security, and Files, Settings, Welcome, and the menu bar panel.

## Needs the owner's hands

Sammy's tests and test copies never change this Mac, so these have only run as dry runs:

- **Settings:** a real change and its undo, an administrator change with the password dialog, the restart queue, Use Recommended, and Set Up This Mac on a freshly erased Mac. Sammy marks a change Not Kept when macOS ignores it. Three-finger drag after a real restart: it was lost once, and now changes every place macOS keeps it.
- **Full Disk Access:** Safari's settings, App Permissions, and device backups with real data.
- **Clean Up:** a whole-disk map with Full Disk Access, moving things to the Trash with a password, Erase Now, Maintenance, a real app update, and the notice after an app is deleted. Similar photos hasn't run on the real Photos library.
- **Privacy:** a new MAC address (macOS 27 may not keep it) and computer name, Forget Wi-Fi, Wipe Traces (Terminal history, file previews, and crash reports are new), clearing copied passwords, Encrypted DNS (approving the profile on macOS 27, which marks this kind as deprecated, and reading it back), turning startup items off, camera and microphone alerts, and every Lock Down step.
- **Security:** quarantining something real, and the warning before a VirusTotal upload.
- **Files:** a long or HDR video, right-click › Services in Finder, and dropping files on the Dock and menu bar icons.

## Known gaps

- No trustworthy source confirms the settings keys for Mail and some of Safari's privacy choices, so they're left out rather than guessed.
- macOS has no readable list of which iCloud services are on, so that page links to System Settings.
- A disk image whose opening times out is closed afterward; no test covers that.
- Releases aren't notarized, so macOS asks once to allow Sammy and again for Full Disk Access after an update.
