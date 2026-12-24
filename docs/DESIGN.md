# Design

One feel for Billy, Sammy, and Manny, as if one careful developer made all three. This file is the same in each app. When a choice isn't covered here, ask what Apple's own team would ship, and check Apple's current docs before using a new API.

## Logic first

- **One home for each thing.** Every action is easy to reach, and no setting is shown in two places at once.
- **The app does the thinking.** Start with the choice most people want. Leave out what can't be used, or say in a few words why it's off.
- **Choosing one of several:** two to four short choices are a segmented control (`LabeledSegmentedPicker` in a form). Five or more are one drop-down, never a grid or row of buttons.
- **Plain names lead.** "Instagram Post" first, then the ratio, then the pixels. Technical detail sits beside the name or in a tooltip.
- **Say it once.** A title, a warning, or a count appears in one place on a screen.
- **Nothing is lost.** Anything that changes files or settings can be undone, or asks first. Work in progress survives switching away, quitting, and a full disk.
- **Say what happened.** An error names the problem and offers the next step. Something slow shows progress and can be stopped. An empty screen says what goes there and how to start.

## Glass and controls

- Use Apple's newest native Liquid Glass and material APIs only: `glassEffect`, `GlassEffectContainer`, `.glass`, `.glassProminent`, system materials. Never imitate glass with blurs, gradients, or stacked shapes.
- Use Apple's own controls, never look-alikes: `Picker`, `Toggle`, `Slider`, `Menu`, `ProgressView`, AVKit, and AppKit where SwiftUI falls short.
- Glass is for controls and navigation that float above content. Content sits flat on standard backgrounds and materials. Glass never sits on glass.
- **Buttons:** `.glass`, and `.glassProminent` for the one main action, in rows and sheets too. A button inside something that's already glass (a popover, a glass bar) stays `.bordered`. A toolbar draws its own.
- **On/off buttons:** a `Toggle` with `.toggleStyle(.button)`, prominent while it's on. Never a ring drawn around a button.
- Glass over pictures or video may be `.clear`, with a 35% dim when the picture is bright.

## Shape, space, and color

- Controls are capsules: `capsuleControls()` at each window's root. Only pictures and multi-line panels have rounded corners, from `Design.radius…`. A nested corner is the outer radius minus the padding.
- Spacing comes from `Design.spacing…`.
- Controls keep their regular size. A crowded bar moves items into a menu; it never shrinks them.
- System text styles only. Sizes, times, and counts that change use `rollingNumber`.
- One accent, the system's. Green works, orange needs attention, red deletes or records. Nothing is colored for decoration.
- Windows have a sensible smallest size, and nothing is cut off at it.

## Motion

- Use the named motions in `Shared/Design.swift` (`.response`, `.panel`, `.pop`, and the rest). No view writes its own duration or curve.
- Leaving is quicker than arriving. Only something the person just made may bounce.
- Reduce Motion is handled there, in one place.

## Speed

- The app answers in the same moment as the click. Files, pictures, network, and search run off the main thread; a stall over 100 ms is a bug.
- Nothing runs when nobody is looking: no idle timers, no redrawing what didn't change.
- A closed window frees its memory.

## The same in every app

| Part | How it works everywhere |
|---|---|
| Settings (⌘,) | Grouped forms with short notes. General first, then the app's own panes, then Updates (in an app that updates itself) and Advanced. It reopens on the last pane. Up to eight panes sit in the toolbar at one fixed size; more go in a sidebar. |
| Settings › Advanced | Troubleshooting: Copy Summary, Save Log, Log slow moments, and the data folder. |
| Settings › Updates | Check automatically, how often, download by itself, Check Now. |
| Help menu | Welcome to the app, Troubleshooting, the app on GitHub. |
| App menu | Check for Updates… under About, in an app that updates itself. |
| Welcome | Opens once, and again from Help. What macOS must allow is a checklist with live status: green works, orange is needed, gray is up to you. |
| Picture shapes | `ShapeRow`: outline, everyday name, ratio at the trailing edge. The closed menu shows `ChosenShapeLabel`, with the size in pixels beside or below. No brand logos. |
| Preferences | Anything that can be a preference is one, and it's kept. |
| Words | Plain and short. "Open <App> at login", Title Case buttons, sentence-case switches, "…" when a button asks for more. |

## Before calling a screen done

1. Run it and look at it, in light and dark, at its smallest size and a large one.
2. Try it empty, full, busy, and failed, with long names.
3. Use it with the keyboard alone. Check that every control has a name for VoiceOver.
4. Trackpad: two-finger swipes between pages, pinch to zoom, force click for Quick Look. Never redefine a system gesture.
5. Check that nothing stalled: Settings › Advanced › Log slow moments, or `log stream --predicate 'category == "hang"'`.
