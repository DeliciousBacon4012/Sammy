# Status

What's built and how it was checked. Update this instead of writing dated logs.

## Build and tests

- `scripts/check.sh` builds with warnings as errors and runs the tests under the `.dev` bundle ID.

## Built

- The project, matching Billy's setup: Swift 6, main-actor by default, hardened runtime, no sandbox, macOS 26+, signing from `Config/Signing.local.xcconfig`.
- An empty main window that says what's coming.

## Not built yet

Everything in docs/FEATURES.md.
