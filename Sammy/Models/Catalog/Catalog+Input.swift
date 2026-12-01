import Foundation

// The keyboard, typing, the trackpad, and sound.
nonisolated extension Catalog {
    static let input: [Setting] = keyboard + trackpad + sound

    static let keyboard: [Setting] = [
        .toggle(
            "keyboard.pressAndHold", .keyboard, "Show accents when holding a key", .global("ApplePressAndHoldEnabled"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.convenience, .hidden],
            note: "Off makes a held key repeat (aaaa) instead of offering é, è, and ê.",
            needs: [.logout]
        ),
        .choice(
            "keyboard.keyRepeat", .keyboard, "Key repeat speed", .global("KeyRepeat"),
            [Choice(.int(1), "Fastest, beyond Settings (15 ms)"), Choice(.int(2), "Fastest in Settings (30 ms)"), Choice(.int(6), "Medium (90 ms)")],
            suggest: .int(2), default: .int(6), rating: .recommended, tags: [.speed],
            note: "How fast a held key repeats, for moving through text with the arrow keys or deleting.",
            needs: [.logout]
        ),
        .choice(
            "keyboard.repeatDelay", .keyboard, "Delay before a held key repeats", .global("InitialKeyRepeat"),
            [Choice(.int(10), "Very short, beyond Settings (150 ms)"), Choice(.int(15), "Shortest in Settings (225 ms)"), Choice(.int(25), "Short (375 ms)"), Choice(.int(35), "Medium (525 ms)")],
            suggest: .int(15), default: .int(25), rating: .recommended, tags: [.speed],
            note: "Too short and a normal keypress can start repeating.",
            needs: [.logout]
        ),
        .choice(
            "keyboard.globeKey", .keyboard, "The Globe (fn) key", .user("com.apple.HIToolbox", "AppleFnUsageType"),
            [Choice(.int(0), "Does Nothing"), Choice(.int(1), "Changes Input Source"), Choice(.int(2), "Shows Emoji & Symbols"), Choice(.int(3), "Starts Dictation")],
            suggest: .int(2), rating: .optional, tags: [.convenience],
            note: "What pressing it on its own does."
        ),
        .toggle(
            "keyboard.doubleSpacePeriod", .keyboard, "Type a period with two spaces", .global("NSAutomaticPeriodSubstitutionEnabled"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.convenience],
            note: "Off stops stray periods appearing when you type two spaces on purpose."
        ),
        .toggle(
            "keyboard.autocorrect", .keyboard, "Correct spelling automatically", .global("NSAutomaticSpellingCorrectionEnabled"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.convenience],
            note: "Misspellings are still underlined; they just aren't changed as you type."
        ),
        .toggle(
            "keyboard.autocapitalize", .keyboard, "Capitalize words automatically", .global("NSAutomaticCapitalizationEnabled"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.convenience],
            note: "Off leaves capitals to you, handy for code and usernames."
        ),
        .toggle(
            "keyboard.smartQuotes", .keyboard, "Use smart quotes", .global("NSAutomaticQuoteSubstitutionEnabled"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.developer, .convenience],
            note: "Off keeps straight quotes, so code and Terminal commands you paste still work."
        ),
        .toggle(
            "keyboard.smartDashes", .keyboard, "Use smart dashes", .global("NSAutomaticDashSubstitutionEnabled"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.developer],
            note: "Off keeps -- as two hyphens instead of turning it into a long dash."
        ),
        .toggle(
            "keyboard.inlinePrediction", .keyboard, "Show inline predictive text", .global("NSAutomaticInlinePredictionEnabled"),
            suggest: false, defaultOn: true, rating: .optional, tags: [.convenience, .declutter],
            note: "The gray suggestions ahead of the text cursor that Tab accepts."
        ),
        .toggle(
            "keyboard.inputBubble", .keyboard, "Show the input source by the text cursor", .global("TSMLanguageIndicatorEnabled"),
            suggest: false, defaultOn: true, rating: .recommended, tags: [.declutter, .hidden],
            note: "The little ABC or Caps Lock bubble that pops up next to where you type.",
            needs: [.logout]
        ),
        .toggle(
            "keyboard.standardFunctionKeys", .keyboard, "Use F1, F2, and so on as standard keys", .global("com.apple.keyboard.fnState"),
            suggest: false, defaultOn: false, rating: .optional, tags: [.developer, .convenience],
            note: "The top row sends F1–F12 to apps; hold fn for brightness, volume, and the rest.", owner: false
        ),
        .toggle(
            "keyboard.fullKeyboardAccess", .keyboard, "Tab moves between all controls", .global("AppleKeyboardUIMode"),
            on: .int(2), off: .int(0), suggest: true, defaultOn: false, rating: .optional, tags: [.convenience],
            note: "Tab reaches every button in dialogs, not just text fields, so you can answer without the mouse.", owner: false
        ),
    ]

    static let trackpad: [Setting] = [
        .choice(
            "trackpad.clickPressure", .trackpad, "Click pressure", .recipe(.trackpadClickPressure),
            [Choice(.int(0), "Light"), Choice(.int(1), "Medium"), Choice(.int(2), "Firm")],
            suggest: .int(0), default: .int(1), rating: .optional, tags: [.convenience],
            note: "For the built-in trackpad and a Magic Trackpad."
        ),
        .toggle(
            "trackpad.mouseAcceleration", .trackpad, "Mouse acceleration", .recipe(.mouseAcceleration),
            suggest: false, defaultOn: true, rating: .optional, tags: [.convenience, .hidden],
            note: "Off makes the pointer move the same distance for the same hand movement, whatever the speed. For a mouse; the trackpad isn't affected.", owner: false,
            needs: [.logout]
        ),
        .toggle(
            "trackpad.tapToClick", .trackpad, "Tap to click", .recipe(.tapToClick),
            suggest: true, defaultOn: false, rating: .optional, tags: [.convenience],
            note: "A light tap clicks, without pressing down.", owner: false,
            needs: [.logout]
        ),
        .toggle(
            "trackpad.threeFingerDrag", .trackpad, "Drag with three fingers", .recipe(.threeFingerDrag),
            suggest: true, defaultOn: false, rating: .optional, tags: [.convenience],
            note: "Move windows and select text by sliding three fingers, no clicking. Three-finger swipes between Spaces become four-finger swipes.", owner: false,
            needs: [.logout]
        ),
        .toggle(
            "trackpad.naturalScrolling", .trackpad, "Natural scrolling", .global("com.apple.swipescrolldirection"),
            suggest: true, defaultOn: true, rating: .optional, tags: [.convenience],
            note: "Content follows your fingers, like on iPhone. Off scrolls the other way, like an old mouse wheel; it changes mice too.", owner: false,
            needs: [.logout]
        ),
    ]

    static let sound: [Setting] = [
        .toggle(
            "sound.interfaceEffects", .sound, "Play interface sound effects", .global("com.apple.sound.uiaudio.enabled"),
            on: .int(1), off: .int(0), suggest: false, defaultOn: true, rating: .optional, tags: [.declutter],
            note: "Sounds like emptying the Trash or a screenshot's shutter.", owner: false,
            needs: [.logout]
        ),
        .toggle(
            "sound.volumeFeedback", .sound, "Play a sound when changing the volume", .global("com.apple.sound.beep.feedback"),
            on: .int(1), off: .int(0), suggest: false, defaultOn: false, rating: .optional, tags: [.declutter],
            note: "Hold Shift while changing the volume to hear it once.", owner: false
        ),
        .toggle(
            "sound.startupChime", .sound, "Play the startup chime", .recipe(.startupChime),
            suggest: false, defaultOn: true, rating: .optional, tags: [.opsec],
            note: "A quiet start, say in a library or a meeting.", owner: false
        ),
    ]
}
