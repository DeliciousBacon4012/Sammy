import SwiftUI

/// A word or two on a Liquid Glass capsule, for a state like "Pending", "Allowed", or "−85%". Every
/// badge in Sammy is this one: with a color the glass is tinted that color, without one it's a
/// quiet, clear tag.
struct Badge: View {
    private let text: Text
    private let color: Color?

    init(_ key: LocalizedStringKey, color: Color? = nil) {
        text = Text(key)
        self.color = color
    }

    @_disfavoredOverload
    init(_ title: some StringProtocol, color: Color? = nil) {
        text = Text(title)
        self.color = color
    }

    init(title: String, color: Color) {
        self.init(title, color: color)
    }

    var body: some View {
        text
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .glassEffect(color.map { .regular.tint($0.opacity(0.22)) } ?? .regular, in: .capsule)
    }
}
