# Sammy

A native macOS app for the settings worth changing, plus tools to clean up, protect privacy, and work with files. Inspired by O&O ShutUp10. SwiftUI and AppKit, Swift 6, macOS 26+. The only third-party code is Sparkle (updates) and YARA (the malware scan); add no others.

## Where to look

| File | What it's for |
|---|---|
| [docs/DESIGN.md](docs/DESIGN.md) | How it looks, feels, and answers. **Read it before changing anything visible.** The same in Billy, Sammy, and Manny |
| [docs/SHARED.md](docs/SHARED.md) | The code the three apps share, releasing, and troubleshooting |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | How Sammy's code fits together |
| [docs/STATUS.md](docs/STATUS.md) | What's checked, what isn't, and known gaps |
| [docs/FEATURES.md](docs/FEATURES.md) | The owner's wishlist. Its rules bind every change |
| [docs/UI-NAMES.md](docs/UI-NAMES.md) | The names the owner uses for UI parts |
| docs/history | Old logs. Don't work from them |

## Changing the owner's Mac

Sammy's whole job is changing system settings, so these rules come first:

- Never apply a setting to the owner's Mac while developing. Launch test copies with `-SammyDryRun 1`, which reads everything but writes nothing and logs what it would have done. Tests use an in-memory preferences store and a fake command runner. Never trigger the admin prompt, restart apps, or restart the Mac.
- Every change can be undone. Record the old value, including "not set", before writing, and keep the history across launches.
- Commands run through one runner with absolute paths and argument lists, never a shell. The one exception is the admin batch, whose script is built only from the catalog's commands with validated, quoted values.
- Change only what the user flipped. Nothing changes in bulk without showing the list first.
- Tests never write to ~/Library/Preferences. A settings suite or preferences domain in a test is a full file path in a temporary folder, removed afterwards; the preferences daemon writes a named domain's empty file back even after it's deleted.

## Rules

- The parts the three apps share (`Sammy/Shared`, `scripts`, DESIGN.md, SHARED.md) are identical in all three. Follow SHARED.md when changing one, and keep app-specific code out of them.
- Keep the main thread free. Reading settings, running commands, and file work run in the background.
- Don't call something done because it builds. Run it and look at it.
- Run `scripts/check.sh` before every commit. Never commit to `main`; work on a branch. Ask the owner before merging, releasing, or changing a repository's visibility.
- This repository is public. Keep the owner's name, email, and other personal details out of code, commits, and logs.
- Keep one doc for each job. Correct STATUS.md in place; don't add dated logs.

## Building

- In Xcode: open `Sammy.xcodeproj`, use the Sammy scheme, and run on My Mac.
- Test builds use a separate bundle ID ending in `.dev`, as `scripts/check.sh` does, so they never share the real app's Full Disk Access entry.

## Data

Bundle ID `io.github.deliciousbacon4012.Sammy`. Data lives in Application Support under the bundle ID.
