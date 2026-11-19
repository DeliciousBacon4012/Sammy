# Status

What's built and how it was checked. Update this instead of writing dated logs.

## Build and tests

- `scripts/check.sh` builds with warnings as errors and runs the tests under the `.dev` bundle ID.

## Built

- The project, matching Billy's setup: Swift 6, main-actor by default, hardened runtime, no sandbox, macOS 26+, signing from `Config/Signing.local.xcconfig`.
- An empty main window that says what's coming.
- **The catalog:** all 135 items from the owner's setup script, in 17 sections, each with a plain-English title, a note, a rating (54 Recommended, 77 Optional, 4 Risky), and tags. Checked by `CatalogTests` and against the script's keys; nothing reads or applies them yet.

## Not built yet

Everything in docs/FEATURES.md.
