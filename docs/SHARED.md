# Shared by Billy, Sammy, and Manny

Three separate apps by the same developer. Each does its own job; everything around that job looks, reads, and behaves the same. This file, `<App>/Shared`, and the shared scripts are identical in all three.

## What everyone gets

| Part | How it works everywhere |
|---|---|
| Settings (⌘,) | Grouped forms with short notes. General first; then the app's own panes; Updates (in an app that updates itself) and Advanced last. It reopens on the pane used last. Up to eight panes sit in the toolbar at one fixed size; more go in a sidebar. |
| Settings › Advanced | Troubleshooting: Copy Summary, Save Log, Log slow moments, and the data folder. |
| Settings › Updates | Check automatically, how often, download by itself, Check Now. |
| Help menu | Welcome to the app, Troubleshooting, the app on GitHub. |
| App menu | Check for Updates… under About, in an app that updates itself. |
| Welcome | Opens once, and again from Help. What macOS must allow is a checklist with live status: green works, orange is needed, gray is up to you. |
| Motion | Named motions only (`.response`, `.panel`, `.pop`, …). Reduce Motion is honored in one place. |
| Buttons | Apple's glass: `.buttonStyle(.glass)`, and `.glassProminent` for the main action. Settings pages and `GlassNote` set it themselves. A button inside something that is already glass (a popover, a glass bar or panel) stays `.bordered`, and a toolbar draws its own. |
| On/off choices | `Toggle` with `.toggleStyle(.button)`: `.glassProminent` while it's on, `.glass` while it's off. Never a ring drawn around a button. |
| Choosing one of several | Two to four short choices: `LabeledSegmentedPicker`. Five or more: one drop-down (`Picker`), never a grid or row of buttons. The menu says what each choice is for in plain words, and leaves out what can't be used. |
| Picture shapes | `ShapeRow`: outline, everyday name ("Instagram Post"), ratio at the trailing edge. The closed menu shows `ChosenShapeLabel`, and the size in pixels is beside or below it. No brand logos. |
| Glass and controls | Apple's own APIs only (`glassEffect`, `GlassEffectContainer`, the glass button styles, system materials, system controls). No glass made from blurs, gradients, or stacked shapes, and no stand-ins for a system control. |
| Shapes | Capsule controls; rounded corners from `Design.radius…` for pictures and panels. |
| Changing numbers | `rollingNumber`. |
| Colors | The system accent. Green works, orange needs attention, red deletes or records. |
| Words | "Open <App> at login", Title Case buttons, sentence-case switches, "…" when a button asks for more. |

## Where things go in the code

```
<App>/App        entry point, windows, menus
<App>/Features   one folder per screen; Settings and Welcome always exist
<App>/Models     plain values
<App>/Services   files, network, macOS
<App>/Shared     the same files in every app; don't put anything app-specific here
<App>/Support    small helpers only this app uses
Config           Info.plist, entitlements, signing
docs             ARCHITECTURE, STATUS, FEATURES, UI-NAMES, and this file
scripts          app.sh (this app's values), check.sh, release.sh, shared.sh
```

## Changing a shared part

1. Change it in one app, and run `scripts/shared.sh update`.
2. `scripts/shared.sh copy <other app's folder>…` puts it in the others.
3. Run `scripts/check.sh` in each. It fails if a shared file was changed without step 1.

`scripts/shared.sh compare <folder>…` lists anything that has drifted. An app can leave out a shared file it doesn't use: Sammy has no `PictureShapes`; Manny has no `Updater`, `UpdatesSettingsView`, `ChecklistRow`, or `UnreadableFile` (its `JSONFileWriter` does that job).

## Releasing

1. On a branch, raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`.
2. `scripts/check.sh`, then `scripts/release.sh`. It checks the signature, looks for anything personal, and makes the DMG.
3. For an app with updates, put the printed item at the top of `appcast.xml` with the release notes.
4. Publish the GitHub release with the DMG, then merge, so the feed never offers a file that isn't there.

Updates need a public repository: the feed and the DMG are read without signing in.

## When something goes wrong

1. Settings › Advanced › Copy Summary: version, macOS, Mac, displays, and the latest errors.
2. Save Log… for everything since launch. Logs carry error codes, never file names, keys, or content.
3. Slow or frozen: turn on Log slow moments, make it happen, save the log, and look for "Main thread blocked".
4. A test copy has the bundle ID ending in `.dev` and never checks for real updates. `-<App>Debug…` launch arguments are listed in each app's ARCHITECTURE.md or CLAUDE.md.
