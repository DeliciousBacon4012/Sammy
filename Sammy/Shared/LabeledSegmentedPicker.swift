import SwiftUI

/// A native segmented picker beside its label. SwiftUI gives it macOS's own
/// Liquid Glass look, hit testing, keyboard navigation, and accessibility; nothing is drawn
/// over it.
struct LabeledSegmentedPicker<Value: Hashable, Item: View>: View {
    private let title: LocalizedStringKey
    @Binding private var selection: Value
    private let options: [Value]
    private let name: (Value) -> String
    private let item: (Value) -> Item
    /// Under its label at full width, for choices written as words, which don't fit beside one.
    private let stacked: Bool

    /// - Parameters:
    ///   - name: The choice's name, for its tooltip and VoiceOver.
    ///   - item: How the choice looks: a short word or a symbol.
    init(
        _ title: LocalizedStringKey,
        selection: Binding<Value>,
        options: [Value],
        name: @escaping (Value) -> String,
        stacked: Bool = false,
        @ViewBuilder item: @escaping (Value) -> Item
    ) {
        self.title = title
        _selection = selection
        self.options = options
        self.name = name
        self.stacked = stacked
        self.item = item
    }

    var body: some View {
        if stacked {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                picker.frame(maxWidth: .infinity)
            }
        } else {
            LabeledContent(title) { picker }
        }
    }

    private var picker: some View {
        Picker(title, selection: $selection) {
            // Only what a choice needs. macOS keeps this block after the window closes, so if it
            // held the row, it would keep whatever the selection belongs to in memory too.
            ForEach(options, id: \.self) { [name, item] option in
                item(option)
                    .tag(option)
                    .help(name(option))
                    .accessibilityLabel(name(option))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}
