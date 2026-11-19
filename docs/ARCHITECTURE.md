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

`Features/Settings/SettingsWindow` is a split view: categories in the sidebar, with counts, and the long list beside them. `SettingsModel` holds the readings, reads again on ⌘R and whenever Sammy comes to the front, and applies the search and the Filter menu. Search matches every word against the title, note, category, rating, tags, and the preferences key itself. Filters (show all, changed from the macOS default, or not as suggested; ratings; tags, where ticking several shows settings with any of them) are kept between launches. Each `SettingRow` shows the title, a dot when it differs from macOS's default, the note, the rating badge, tags, requirement icons, the current value, and Sammy's suggestion when it differs.

## The plan

The rest isn't built yet; docs/STATUS.md says what is.

- **Writing:** the same preferences store and command runner, extended to write, behind protocols so tests and dry runs never touch the Mac.
- **Admin batch:** collects the admin commands of one apply into a single script and runs it through the standard macOS administrator prompt, once.
- **History:** before any write, the old value (or "not set") goes into a journal in Application Support, so every change can be undone, one at a time or all together, across launches.
- **App restarts:** the Dock, Finder, the menu bar, and other apps are asked to quit and relaunch after the settings they read change.
- **Restart queue:** settings that can break things are held, then applied together right before the Mac restarts.
- **Dry run:** `-SammyDryRun 1` swaps the writers for loggers, for checking the app without changing the Mac.
