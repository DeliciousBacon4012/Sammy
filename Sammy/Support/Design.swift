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
    static let radiusS: CGFloat = 12
    static let radiusM: CGFloat = 18
    static let radiusL: CGFloat = 28
}

extension View {
    /// Native capsule shapes for every button and text field in this view and those inside it.
    /// Buttons pick Liquid Glass themselves (`.glass`, or `.glassProminent` for the main action),
    /// so toolbar buttons keep the toolbar's own glass.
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

/// Each is nil, so changes happen at once, while Reduce Motion is on: every call site
/// honors it without checking.
extension Animation {
    /// Direct feedback such as selection and toggles: quick and settled, no overshoot.
    /// Kept short so the app answers in the same beat as the click.
    static var response: Animation? { reducesMotion ? nil : .snappy(duration: 0.22) }
    /// Panels and cards arriving: a soft spring with a little give.
    static var panel: Animation? { reducesMotion ? nil : .smooth(duration: 0.34, extraBounce: 0.06) }
    /// Something the user just made, like a new mark: a lively pop.
    static var pop: Animation? { reducesMotion ? nil : .bouncy(duration: 0.32, extraBounce: 0.12) }

    private static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

/// Trackpad feedback, using Apple's patterns for the Mac. Silent without a Force Touch trackpad.
enum Haptics {
    /// Something dragged lined up or reached its limit: a zoom stop, a docked panel.
    static func alignment() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    /// Anything else worth feeling, like landing on a page or flicking a thumbnail away.
    static func generic() { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
}
