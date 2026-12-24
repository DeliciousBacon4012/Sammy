# Sammy

A native macOS app for the settings worth changing: the obvious ones most people change, the privacy and telemetry ones, and the hidden ones that otherwise need Terminal. Inspired by O&O ShutUp10. SwiftUI and AppKit, Swift 6, macOS 26+. The one third-party package is Sparkle, for Sammy's own updates.

Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how the code fits together and [docs/STATUS.md](docs/STATUS.md) for what's verified. [docs/FEATURES.md](docs/FEATURES.md) is the owner's wishlist, and its rules bind every change. [docs/UI-NAMES.md](docs/UI-NAMES.md) lists the names the owner uses for UI parts.

## Rules

- Use Apple's newest native Liquid Glass and material APIs only. Never imitate glass with blurs, gradients, or stacked shapes. Check the current docs before using a new API.
- Follow Apple's material rules: glass is for controls and navigation floating above content, never in the content layer, and never on top of other glass. Standard controls get it for free. Buttons use Apple's `.glass` and `.glassProminent` styles, in rows and sheets too (the owner's choice); docs/SHARED.md has the rule.
- Everything is capsule-shaped, as the owner asked: buttons, pop-ups, segmented controls, text fields, badges. Apply `capsuleControls()` at each window's root. Only multi-line panels use rounded corners.
- Don't shrink controls to fit. Use the system's regular control size and native toolbars, and leave room.
- The parts Billy, Sammy, and Manny share are in `Sammy/Shared`, `scripts`, and [docs/SHARED.md](docs/SHARED.md), identical in all three. Follow SHARED.md when changing one, and keep app-specific code out of them.
- Motion comes from `Animation.response`, `.panel`, and `.pop` in `Shared/Design.swift`, and honors Reduce Motion. No linear or keyframe-looking animation.
- Keep the main thread free. Reading settings, running commands, and file work run in the background.
- Every screen handles keyboard, pointer, trackpad gestures, VoiceOver, and light and dark mode.
- Anything that can be a preference is one, and it persists.
- Don't call something done because it builds. Run it and click through it.
- Keep one doc for each job. Update STATUS.md instead of writing dated logs.

## Changing the owner's Mac

Sammy's whole job is changing system settings, so these rules come first:

- Never apply a setting to the owner's Mac while developing. Launch test copies with `-SammyDryRun 1`, which reads everything but writes nothing and logs what it would have done. Tests use an in-memory preferences store and a fake command runner. Never trigger the admin prompt, restart apps, or restart the Mac.
- Every change can be undone. Record the old value, including "not set", before writing, and keep the history across launches.
- Commands run through one runner with absolute paths and argument lists, never a shell. The one exception is the admin batch, whose script is built only from the catalog's commands with validated, quoted values.
- Change only what the user flipped. Nothing changes in bulk without showing the list first.
- Tests never write to ~/Library/Preferences. A settings suite or preferences domain in a test is a full file path in a temporary folder, removed afterwards; the preferences daemon writes a named domain's empty file back even after it's deleted.

## Building

- In Xcode: open `Sammy.xcodeproj`, use the Sammy scheme, and run on My Mac.
- Test builds without signing must use a separate bundle ID, so they never share the real app's Full Disk Access entry: `scripts/check.sh` builds with warnings as errors and runs every test that way. Run it before every commit.

## Data

Bundle ID `io.github.deliciousbacon4012.Sammy`. Data lives in Application Support under the bundle ID.
