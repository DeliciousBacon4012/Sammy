# Sammy

The Mac settings worth changing, in one list: the obvious ones most people change, the privacy and telemetry ones, and the hidden ones that otherwise need Terminal. Inspired by O&O ShutUp10. Native, with no third-party code, and everything stays on your Mac.

- **135 settings** in 17 categories, each with a plain-English note, a Recommended, Optional, or Risky rating, and tags like Privacy, Opsec, Speed, and Hidden (Terminal-only).
- **Live values:** every row shows what your Mac is set to now, and marks what you've changed from macOS's default.
- **Search and a Filter menu** by tag, rating, and state.
- **Changes apply at once,** with undo (⌘Z, or History, even after quitting). The Dock and Finder restart for you when needed.
- **Admin changes** (firewall, the Mac's name, Guest user, removing Apple apps) wait as Pending, then apply after one administrator password. From a Standard account, type an admin's name and password.
- **Risky changes** (Gatekeeper, DNS, Bonjour) wait for a restart, then Restart and Apply changes them and restarts the Mac.

See [docs/FEATURES.md](docs/FEATURES.md) for what's planned and [docs/STATUS.md](docs/STATUS.md) for what's checked.

## Install

1. Download the newest `Sammy-<version>.dmg` from [Releases](https://github.com/DeliciousBacon4012/Sammy/releases).
2. Open it and drag **Sammy** onto **Applications**.
3. Open Sammy. If macOS says it can't check the app, open System Settings › Privacy & Security and click **Open Anyway**. This happens once, because the app isn't notarized.
4. To change Safari's settings, add Sammy under System Settings › Privacy & Security › Full Disk Access. After an update, macOS may ask again, since each release has a new signature.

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

Sammy includes [YARA](https://github.com/VirusTotal/yara) 4.6.0 in `Sammy/Vendor/YARA`, under YARA's BSD 3-clause license ([COPYING](Sammy/Vendor/YARA/COPYING)), which the app also carries in its Resources.
