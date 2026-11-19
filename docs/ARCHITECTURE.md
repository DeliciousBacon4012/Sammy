# Architecture

Sammy is a SwiftUI app with AppKit where SwiftUI falls short. Swift 6, main-actor by default, no third-party code.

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

`Models/Setting.swift` describes one setting: a stable ID (profiles and the undo history use it), section, title, note, rating, tags, control (switch, choice, number, text, or one-time action), the suggested value, whether the owner's setup script made the change, what it needs (Full Disk Access, a logout, the login password, or "can't be undone"), the apps to relaunch, and whether it waits for the restart queue.

`Models/Storage.swift` says where it lives: one preferences key (for the user, this Mac only, or a system file under /Library/Preferences, which needs admin), or a `Recipe` for settings that span several keys or need a command, like the firewall or DNS. Admin rights follow from the storage, never from a flag.

`Models/Catalog/` holds the settings themselves, one file per area, in list order. `CatalogTests` checks that IDs are unique, every suggestion fits its control, risky settings wait for a restart, and Safari's settings ask for Full Disk Access.

## The plan

The rest isn't built yet; docs/STATUS.md says what is.

- **Preferences store:** reads and writes user and per-host preferences with CFPreferences, behind a protocol so tests use an in-memory store.
- **Command runner:** runs a fixed executable with an argument list, no shell, for state checks and the few commands that need no admin rights.
- **Admin batch:** collects the admin commands of one apply into a single script and runs it through the standard macOS administrator prompt, once.
- **History:** before any write, the old value (or "not set") goes into a journal in Application Support, so every change can be undone, one at a time or all together, across launches.
- **App restarts:** the Dock, Finder, the menu bar, and other apps are asked to quit and relaunch after the settings they read change.
- **Restart queue:** settings that can break things are held, then applied together right before the Mac restarts.
- **Dry run:** `-SammyDryRun 1` swaps the writers for loggers, for checking the app without changing the Mac.
