# Sammy

The Mac settings worth changing, in one list, plus tools to clean up, protect your privacy, and work with files. Inspired by O&O ShutUp10. Native, built on Apple's own frameworks, and nothing leaves your Mac unless you turn it on.

## Settings

- **177 settings** in 18 categories, each with a plain-English note, a Recommended, Optional, or Risky rating, and tags like Privacy, Opsec, Speed, and Hidden (Terminal-only).
- **Live values:** every row shows what your Mac is set to now, Sammy's recommendation beside it with Use to apply it, and marks what you've changed from macOS's default.
- **Use Recommended:** review every Recommended setting your Mac doesn't follow yet, tick the ones you want, and apply them in one step.
- **Ask Sammy:** type something like "make the Dock faster" in the search field, and Apple Intelligence picks the settings on your Mac for you to review.
- **Set Up This Mac:** saves every setting to one file, then puts them all back after a wipe or on another Mac. It shows what would change first and asks for your password once.
- **Status bar:** FileVault, System Integrity Protection, Gatekeeper, the firewall, Full Disk Access, and your account type at a glance, each with what it means and where to change it.
- **Search and a Filter menu** by tag, rating, and state.
- **Changes apply at once,** with undo (⌘Z, or History, even after quitting). The Dock, Finder, and menu bar restart for you when needed.
- **Checked after a restart:** Sammy looks again at everything it set, and offers to apply what macOS put back.
- **Admin changes** (firewall, the Mac's name, Guest user, automatic updates, removing Apple apps) wait as Not Applied Yet, then apply after one administrator password. Quitting or restarting doesn't lose them. From a Standard account, type an admin's name and password.
- **Changes that can break things** (Gatekeeper, DNS, Bonjour) wait for a restart, then Restart and Apply changes them and restarts the Mac.

## Tools

- **Smart Care:** one scan for junk, leftovers, big files, copies, upkeep, and anything suspicious, with a card for each to review or run.
- **Clean Up:** System Junk (caches, logs, used installers, and broken preferences), Large & Old Files and Duplicates (home folder or whole disk), Maintenance (flush DNS, reindex Spotlight, thin snapshots, rebuild Launch Services, free memory, verify the disk), remove apps with their leftovers (and put them back), App Updates for Sparkle, Homebrew, and App Store apps (checked only when you turn it on), Orphaned Files, Developer Files, Plug-ins, Installer Packages, Disk Map, iCloud Drive (with Free Up Space for files not opened lately), Device Backups, and Photos (big videos, screenshots, duplicates, and similar photos).
- **Privacy:** Network Identity (MAC address and computer name), Wi-Fi Networks, Camera & Microphone alerts, Listening Apps, Lock Down, Wipe Traces, Startup Items, and App Permissions, plus a guide in the Privacy settings to what iCloud syncs.
- **Security:** Suspicious Items and Malware Scan (Quick, Full, or Custom, with Apple's XProtect rules), with VirusTotal checks only when you ask.
- **Files:** Compress videos, pictures, PDFs, and GIFs; Remove Details and Blur Details before sharing; Transcribe, Translate, Make Searchable, and Cut Out Subject, all on your Mac; and Verify Download.
- **Menu bar icon:** what's waiting for a password or a restart, and quick actions.

See [docs/FEATURES.md](docs/FEATURES.md) for what's planned and [docs/STATUS.md](docs/STATUS.md) for what's checked.

## Install

1. Download the newest `Sammy-<version>.dmg` from [Releases](https://github.com/DeliciousBacon4012/Sammy/releases).
2. Open it and drag **Sammy** onto **Applications**.
3. Open Sammy. If macOS says it can't check the app, open System Settings › Privacy & Security and click **Open Anyway**. This happens once, because the app isn't notarized.
4. To change Safari's settings, and for the tools that look in protected folders, add Sammy under System Settings › Privacy & Security › Full Disk Access. Sammy shows a note with a button to that page when it needs it. After an update, macOS may ask again, since each release has a new signature.

From 1.2.0 on, Sammy updates itself: it checks once a day, and Sammy › Check for Updates… checks now. Settings › Updates changes how.

## Requirements

- macOS 26 Tahoe or later.
- Xcode 27 or later to build.

## Build from source

1. Clone the repository and open `Sammy.xcodeproj` in Xcode.
2. Select the **Sammy** scheme and **My Mac**, then press ⌘R.

To check a change the way every commit is checked:

```sh
scripts/check.sh
```

## License

MIT. See [LICENSE](LICENSE).

Sammy includes [YARA](https://github.com/VirusTotal/yara) 4.6.0 in `Sammy/Vendor/YARA`, under YARA's BSD 3-clause license ([COPYING](Sammy/Vendor/YARA/COPYING)), which the app also carries in its Resources. It updates itself with [Sparkle](https://sparkle-project.org), under Sparkle's MIT license ([Sparkle-LICENSE.txt](Sammy/Vendor/Sparkle/Sparkle-LICENSE.txt)), also in its Resources.
