import SwiftUI

/// A note above a list, in the same glass capsule as the bars along the bottom, with its buttons
/// beside it. The full story goes in `help`, so the note itself stays one line.
struct GlassNote<Actions: View>: View {
    let text: Text
    let systemImage: String
    var tint: Color?
    var help: Text?
    @ViewBuilder var actions: () -> Actions

    init(_ text: Text, systemImage: String, tint: Color? = nil, help: Text? = nil,
         @ViewBuilder actions: @escaping () -> Actions) {
        self.text = text
        self.systemImage = systemImage
        self.tint = tint
        self.help = help
        self.actions = actions
    }

    var body: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                Label {
                    text.lineLimit(2)
                } icon: {
                    Image(systemName: systemImage)
                        .foregroundStyle(tint ?? .secondary)
                }
                .font(.callout)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(tint.map { .regular.tint($0.opacity(0.1)) } ?? .regular, in: .capsule)
                .help(help ?? text)
                actions()
                    .buttonStyle(.glass)
            }
        }
    }
}

extension GlassNote where Actions == EmptyView {
    init(_ text: Text, systemImage: String, tint: Color? = nil, help: Text? = nil) {
        self.init(text, systemImage: systemImage, tint: tint, help: help) { EmptyView() }
    }
}
