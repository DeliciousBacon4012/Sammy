import AppKit
import SwiftUI

/// Shared spacing, corner radii, and motion, so every screen lines up and moves the same way.
enum Design {
    static let spacingXS: CGFloat = 4
    static let spacingS: CGFloat = 8
    static let spacingM: CGFloat = 12
    static let spacingL: CGFloat = 16
    static let spacingXL: CGFloat = 24

    /// Controls are capsules. These are for what can't be one: images and multi-line panels,
    /// kept round enough to sit comfortably beside them.
    static let radiusXS: CGFloat = 6
    static let radiusS: CGFloat = 12
    static let radiusM: CGFloat = 18
    static let radiusL: CGFloat = 28
}

extension View {
    /// Native capsule shapes for every button and text field in this view and those inside it.
    /// Each button still picks its own style (`.glass`, `.glassProminent`, or the default).
    @ViewBuilder
    func capsuleControls() -> some View {
        if #available(macOS 27, *) {
            buttonBorderShape(.capsule)
                .textInputBorderShape(.capsule)
        } else {
            buttonBorderShape(.capsule)
        }
    }
}

extension View {
    /// A size, count, or percent that changes in place rolls from the old figure to the new one,
    /// digit by digit, on fixed-width digits so the text around it holds still.
    func rollingNumber(_ value: some Equatable) -> some View {
        monospacedDigit()
            .contentTransition(.numericText())
            .animation(.response, value: value)
    }
}

extension View {
    /// Where dropped files would land: the same tinted outline on every page that takes them.
    func dropHighlight(_ isTargeted: Bool) -> some View {
        overlay {
            if isTargeted {
                ZStack {
                    RoundedRectangle(cornerRadius: Design.radiusM).fill(.tint.opacity(0.06))
                    RoundedRectangle(cornerRadius: Design.radiusM).strokeBorder(.tint, lineWidth: 3)
                }
                .padding(Design.spacingS)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(.response, value: isTargeted)
    }
}

extension View {
    /// A symbol that bounces once as it arrives, for a result like "No Malware Found".
    func bounceOnAppear() -> some View {
        modifier(BounceOnAppear())
    }
}

private struct BounceOnAppear: ViewModifier {
    @State private var arrived = false

    func body(content: Content) -> some View {
        content
            .symbolEffect(.bounce, options: .nonRepeating, value: arrived)
            .onAppear { arrived = true }
    }
}

/// Every motion in the app, by what it's for. Views name one of these and never write a duration
/// or a curve of their own.
nonisolated enum Motion: CaseIterable {
    /// Something lights up or shows under the pointer.
    case hover
    /// The moment of a click, on the way down.
    case press
    /// Direct feedback such as selection and toggles: quick and settled, no overshoot.
    /// Kept short so the app answers in the same beat as the click.
    case response
    /// Anything going away: quicker than it came.
    case leave
    /// Tiles and chips taking new places.
    case layout
    /// Panels and cards arriving: a soft spring with a little give.
    case panel
    /// Something the user just made, like a new mark: a lively pop.
    case pop
    /// A decoded tile replacing a small stand-in.
    case decode
    /// A finished result clearing into view.
    case reveal

    static let responseDuration = 0.18
    /// The longest a fade may take while Reduce Motion is on.
    static let reducedFade = 0.15

    /// With Reduce Motion, what only fades stays a short fade and everything that moves happens
    /// at once (nil), so call sites honor it without checking.
    func animation(reduced: Bool) -> Animation? {
        if reduced {
            switch self {
            case .hover, .leave, .decode, .reveal: return .easeOut(duration: Self.reducedFade)
            case .press, .response, .layout, .panel, .pop: return nil
            }
        }
        return switch self {
        case .hover: .smooth(duration: 0.1)
        case .press: .smooth(duration: 0.08)
        case .response: .snappy(duration: Self.responseDuration)
        case .leave: .smooth(duration: 0.14)
        case .layout: .smooth(duration: 0.26)
        case .panel: .smooth(duration: 0.28, extraBounce: 0.04)
        case .pop: .bouncy(duration: 0.32, extraBounce: 0.12)
        case .decode: .smooth(duration: 0.15)
        case .reveal: .smooth(duration: 0.6)
        }
    }

    @MainActor var current: Animation? {
        let animation = animation(reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        #if DEBUG
        return Self.slow ? animation?.speed(0.1) : animation
        #else
        return animation
        #endif
    }

    #if DEBUG
    /// `-<App>DebugSlow YES` plays every motion at a tenth of its speed, to look at it closely.
    private static let slow = UserDefaults.standard.bool(forKey: "\(ThisApp.name)DebugSlow")
    #endif
}

extension Animation {
    static var hover: Animation? { Motion.hover.current }
    static var press: Animation? { Motion.press.current }
    static var response: Animation? { Motion.response.current }
    static var leave: Animation? { Motion.leave.current }
    static var layout: Animation? { Motion.layout.current }
    static var panel: Animation? { Motion.panel.current }
    static func settle(distance: CGFloat, velocity: CGFloat) -> Animation? {
        guard Motion.response.current != nil, abs(distance) > 1 else { return .response }
        return .interpolatingSpring(duration: Motion.responseDuration, bounce: 0, initialVelocity: -velocity / distance)
    }
    static var pop: Animation? { Motion.pop.current }
    static var decode: Animation? { Motion.decode.current }
    static var reveal: Animation? { Motion.reveal.current }

    /// The same motions taking `scale` times as long, for a speed the person chose.
    static func response(scaledBy scale: Double) -> Animation? { Motion.response.current?.speed(1 / scale) }
    static func panel(scaledBy scale: Double) -> Animation? { Motion.panel.current?.speed(1 / scale) }
    static func pop(scaledBy scale: Double) -> Animation? { Motion.pop.current?.speed(1 / scale) }
}

/// Trackpad feedback, using Apple's patterns for the Mac. Silent without a Force Touch trackpad.
enum Haptics {
    /// Settings › General › Haptic feedback, on unless turned off.
    nonisolated static let key = "haptics"
    private static var isOn: Bool { !ThisApp.isTesting && (UserDefaults.standard.object(forKey: key) as? Bool ?? true) }
    /// Something dragged lined up or reached its limit: a zoom stop, a docked panel.
    static func alignment() {
        if isOn { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    }
    /// Anything else worth feeling, like landing on a page or flicking a thumbnail away.
    static func generic() {
        if isOn { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
    }
}
