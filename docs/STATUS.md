# Status

What's built and how it was checked. Update this instead of writing dated logs.

## Build and tests

- `scripts/check.sh` builds with warnings as errors and runs the tests under the `.dev` bundle ID.

## Built

- The project, matching Billy's setup: Swift 6, main-actor by default, hardened runtime, no sandbox, macOS 26+, signing from `Config/Signing.local.xcconfig`.
- **The app icon:** the owner's layered Icon Composer icon (hood, head, and shades on dark red) in `Resources/sammy_app.icon`, compiled with an `.icns` fallback for older places. No menu bar icon: Sammy is a window you open, change things in, and close.
- **The catalog:** all 135 items from the owner's setup script, in 17 sections, each with a plain-English title, a note, a rating (54 Recommended, 77 Optional, 4 Risky), and tags. Checked by `CatalogTests` and against the script's keys.

- **Reading:** every setting reads its current value without changing anything. `SettingsReaderTests` covers preferences (unset, stored as numbers, inverted, per-host, system files, Full Disk Access) and every command parser, using output macOS really prints. A live read on the owner's Mac matched `defaults read` and the status commands for every setting checked; without Full Disk Access, Safari's 11 settings and the title bar icon read as unknown.

- **The list window:** a sidebar of categories with counts, the long list with each setting's current value, a dot for changes from the macOS default, the rating badge, tags, requirement icons, and the suggestion when it differs. Search and the Filter menu (show, ratings, tags) work and persist; `SettingsModelTests` covers them. Checked in the `.dev` build in light and dark mode and with a filter on, and by reading the accessibility tree: each row reads as title, note, rating, and tags, then the switch by name with its state. The controls only show values for now.

## Not built yet

Everything in docs/FEATURES.md.
