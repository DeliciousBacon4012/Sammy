# Sammy: what I want

**How to edit this file**

- One feature per line. Delete a line to drop it, add a line to want it.
- Move a line to **Up next** to make it the priority.
- `[ ]` want it · `[~]` built, needs a real check · `[x]` built and confirmed working
- Add or rename sections freely. Nothing else depends on this layout.

## Up next

<!-- Move lines here. Claude works top to bottom. -->
- [~] The settings catalog: every setting from my setup script, as data with titles, notes, ratings, and tags
- [~] Read each setting's current value on my Mac and show it in the list
- [~] The settings list window, with the Filter menu and search (shows values; changing them is next)
- [~] Apply right away, with undo (settings without admin or a restart)
- [~] Admin changes through one macOS password prompt
- [ ] The restart queue for settings that can break things
- [ ] The status bar (FileVault, SIP, Gatekeeper, firewall, Full Disk Access, account type)
- [ ] Save my setup as a profile and load it on a fresh Mac
- [ ] Research more settings: telemetry, Spotlight and Siri data, more hidden Dock and Finder tweaks
- [ ] Optional: on-device AI search, like "make the Dock faster"

## Rules for Claude

- Look and feel: native Apple Liquid Glass everywhere, never faked. No old-style controls.
- Shape: capsules everywhere, not rectangles.
- Motion: real physics-based Apple animations, never linear or keyframe-looking.
- Speed: snappy and lightweight. No lag, no crashes.
- Settings: if it can be a preference, make it customizable, and keep it through restarts and macOS updates.
- Design: follow Apple's Human Interface Guidelines. Logical, intuitive, clean, not slop.
- Inspiration: O&O ShutUp10's long list of switches with a colored rating on each, and my own setup script.
- Testing: run the real app and click through it, but never change my Mac's settings while doing it.
- Usage limits: at about 98% of the 5-hour or weekly limit, finish the current step, record a checkpoint, and pause until I say "Continue".

## The list

- [~] Every setting from setup.macos.sh: Dock, Windows and Spaces, Finder, TextEdit, Keyboard, Trackpad, Screenshots, Menu Bar, Privacy, Security, Safari, Terminal, Activity Monitor, other apps, Sound, removing Apple apps, and risky ones
- [ ] More settings researched on top: no-brainers most people change, privacy and telemetry, and hidden ones only Terminal can change
- [~] Each setting has a plain-English title and a note on what it does and what you give up
- [~] Each setting is rated Recommended, Optional, or Risky, in green, orange, and red, like ShutUp10
- [~] Each setting is tagged (Convenience, Speed, Looks, Declutter, Privacy, Opsec, Security, Hidden, Developer, Frees Space), and the Filter menu picks several at once, like Billy's Library
- [~] Search by name, note, tag, and the setting's key
- [~] Each row shows what my Mac is set to now, and marks settings I've changed from macOS's default

## Applying

- [~] Most settings apply the moment I flip them, and restart the Dock, Finder, or menu bar when needed
- [ ] Settings that can break things wait in a restart queue; Restart and Apply applies them and restarts the Mac so everything comes up fresh
- [~] Settings that only work after logging out say so (an icon on the row)
- [~] Undo any change, one at a time or all of them, even after quitting Sammy
- [~] Admin changes ask once, in the standard macOS password dialog, for the admin account's name and password (I use a Standard account)
- [ ] Settings that need Full Disk Access (Safari, a few others) explain how to grant it

## Profiles

- [ ] Save my choices as a profile file, and apply a profile on a fresh Mac, with the list shown first
- [ ] Apply all Recommended in one step, with the list shown first
