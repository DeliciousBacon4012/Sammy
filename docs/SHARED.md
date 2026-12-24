# Shared by Billy, Sammy, and Manny

Three separate apps by the same developer. Each does its own job; everything around that job looks, reads, and behaves the same. [DESIGN.md](DESIGN.md) says how they look and feel. This file says how the code, updates, and troubleshooting work. Both files, `<App>/Shared`, and the shared scripts are identical in all three.

## Where things go in the code

```
<App>/App        entry point, windows, menus
<App>/Features   one folder per screen; Settings and Welcome always exist
<App>/Models     plain values
<App>/Services   files, network, macOS
<App>/Shared     the same files in every app; don't put anything app-specific here
<App>/Support    small helpers only this app uses
Config           Info.plist, entitlements, signing
docs             DESIGN and SHARED (the same in every app); ARCHITECTURE, STATUS, FEATURES, UI-NAMES (this app's); history (old logs)
scripts          app.sh (this app's values), check.sh, release.sh, shared.sh
```

## Changing a shared part

1. Change it in one app, and run `scripts/shared.sh update`.
2. `scripts/shared.sh copy <other app's folder>…` puts it in the others.
3. Run `scripts/check.sh` in each. It fails if a shared file was changed without step 1.

`scripts/shared.sh compare <folder>…` lists anything that has drifted. An app can leave out a shared file it doesn't use: Sammy has no `PictureShapes`. Manny has no `ChecklistRow`, `LabeledSegmentedPicker`, `LevelSlider`, `StartOnce`, or `UnreadableFile` (its `JSONFileWriter` does that job).

## Releasing

1. On a branch, raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`.
2. `scripts/check.sh`, then `scripts/release.sh`. It checks the signature, looks for anything personal, and makes the DMG.
3. For an app with updates, put the printed item at the top of its update list, `appcast.xml`, with the release notes.
4. Publish the GitHub release with the DMG first, then the update list, so the list never offers a file that isn't there.

Updates need a public repository: the list and the DMG are read without signing in.

| App | Code | Downloads and update list |
|---|---|---|
| Billy | `Billy-Source` (private) | `Billy` (public, nothing else in it) |
| Sammy | `Sammy` (public) | the same repository |
| Manny | `Manny` (private) | `Manny-Downloads` (public, nothing else in it) |

Each app's signing key is in the owner's login Keychain, under the app's name in lowercase, with a backup outside the repositories. After wiping the Mac, only the backup is left: name it with `SPARKLE_KEY_FILE`.

## When something goes wrong

1. Settings › Advanced › Copy Summary: version, macOS, Mac, displays, and the latest errors.
2. Save Log… for everything since launch. Logs carry error codes, never file names, keys, or content.
3. Slow or frozen: turn on Log slow moments, make it happen, save the log, and look for "Main thread blocked".
4. A test copy has the bundle ID ending in `.dev` and never checks for real updates. `-<App>Debug…` launch arguments are listed in each app's STATUS.md or CLAUDE.md.
