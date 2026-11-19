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

## The plan

Most of this isn't built yet; docs/STATUS.md says what is.

- **Catalog:** every setting is data: an ID, a title, a note, a section, tags, a rating, the control (switch, choice, number, or text), and how it's stored. Most are a preferences key (domain, key, type, and whether it's per-host or a system file); the rest are commands with a matching way to read the current state. Flags say what a setting needs: admin rights, Full Disk Access, a logout, a restart of some app, or the restart queue.
- **Preferences store:** reads and writes user and per-host preferences with CFPreferences, behind a protocol so tests use an in-memory store.
- **Command runner:** runs a fixed executable with an argument list, no shell, for state checks and the few commands that need no admin rights.
- **Admin batch:** collects the admin commands of one apply into a single script and runs it through the standard macOS administrator prompt, once.
- **History:** before any write, the old value (or "not set") goes into a journal in Application Support, so every change can be undone, one at a time or all together, across launches.
- **App restarts:** the Dock, Finder, the menu bar, and other apps are asked to quit and relaunch after the settings they read change.
- **Restart queue:** settings that can break things are held, then applied together right before the Mac restarts.
- **Dry run:** `-SammyDryRun 1` swaps the writers for loggers, for checking the app without changing the Mac.
