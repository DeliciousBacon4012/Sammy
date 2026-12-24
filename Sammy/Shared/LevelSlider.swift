import SwiftUI

/// An ordered choice, like Strict → Enhanced → Deep, as the system's stepped slider: one tick per
/// level, each named under its tick. The arrow keys move one level at a time.
struct LevelSlider<Level: Hashable, Label: View>: View {
    let levels: [Level]
    @Binding var selection: Level
    let name: (Level) -> String
    @ViewBuilder let label: () -> Label

    var body: some View {
        Slider(value: position, in: 0...Double(max(levels.count - 1, 1)), step: 1) {
            label()
        } tick: { value in
            let index = Int(value.rounded())
            guard levels.indices.contains(index) else { return nil }
            return SliderTick(value) { Text(name(levels[index])) }
        }
        .accessibilityValue(Text(name(selection)))
    }

    /// The slider moves through positions 0, 1, 2…; the binding stores the level itself.
    private var position: Binding<Double> {
        Binding {
            Double(levels.firstIndex(of: selection) ?? 0)
        } set: { value in
            let index = min(max(Int(value.rounded()), 0), levels.count - 1)
            if levels.indices.contains(index), levels[index] != selection { selection = levels[index] }
        }
    }
}
