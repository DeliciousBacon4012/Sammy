import SwiftUI

/// Where a row stands. Green means it's working, orange that the app can't do its job
/// without it, and gray that it's up to you.
enum ChecklistState: Hashable {
    case done, needed, optional

    var symbol: String {
        switch self {
        case .done: "checkmark.circle.fill"
        case .needed: "exclamationmark.circle.fill"
        case .optional: "circle.dashed"
        }
    }

    var color: Color {
        switch self {
        case .done: .green
        case .needed: .orange
        case .optional: .secondary
        }
    }
}

/// One thing to allow: its symbol, name, and reason, its status on the trailing side, and
/// whatever changes it underneath. The symbols move when the status changes.
struct ChecklistRow<Actions: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    let reason: LocalizedStringKey
    let state: ChecklistState
    var status: LocalizedStringKey?
    @ViewBuilder let actions: Actions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: Design.spacingM) {
            Image(systemName: symbol)
                .font(.title2)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 32, height: 28)
                .symbolEffect(.bounce, value: state)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Design.spacingS) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title)
                            .font(.headline)
                        Spacer(minLength: Design.spacingS)
                        if let status {
                            Label {
                                Text(status)
                            } icon: {
                                Image(systemName: state.symbol)
                                    .foregroundStyle(state.color)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .font(.callout)
                        }
                    }
                    Text(reason)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions
            }
        }
        .padding(.vertical, Design.spacingXS)
        .symbolEffectsRemoved(reduceMotion)
        .animation(.response, value: state)
        .accessibilityElement(children: .contain)
    }
}
