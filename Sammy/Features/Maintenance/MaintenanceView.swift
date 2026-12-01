import SwiftUI

/// Maintenance: macOS's own upkeep tools, each with what it does and when it last ran. The
/// ticked ones run together, with one password for those that need it.
struct MaintenanceView: View {
    @Bindable var model: MaintenanceModel
    @State private var confirms = false

    var body: some View {
        List {
            ForEach(MaintenanceTask.allCases) { task in
                MaintenanceRow(
                    task: task,
                    isChosen: Binding(
                        get: { model.chosen.contains(task) },
                        set: { if $0 { model.chosen.insert(task) } else { model.chosen.remove(task) } }
                    ),
                    isRunning: model.running.contains(task),
                    outcome: model.outcomes[task],
                    lastRun: model.lastRun[task]
                )
                .disabled(model.isRunning)
            }
        }
        .listStyle(.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaBar(edge: .bottom, spacing: 0) {
            HStack {
                GlassSummary(text: summary, isBusy: model.isRunning)
                Spacer()
                Button("Run…") { confirms = true }
                    .buttonStyle(.glassProminent)
                    .disabled(model.chosen.isEmpty || model.isRunning)
            }
            .padding(Design.spacingM)
        }
        .navigationSubtitle(summary)
        .confirmationDialog(title, isPresented: $confirms) {
            Button("Run") { Task { await model.runChosen() } }
        } message: {
            Text(message)
        }
    }

    private var summary: String {
        if model.isRunning { return String(localized: "Running…") }
        return model.chosen.count == 1 ? String(localized: "1 task ticked") : String(localized: "\(model.chosen.count) tasks ticked")
    }

    private var title: String {
        model.chosen.count == 1 ? String(localized: "Run 1 maintenance task?") : String(localized: "Run \(model.chosen.count) maintenance tasks?")
    }

    private var message: String {
        let admin = model.chosen.filter(\.needsAdmin).count
        return admin == 0
            ? String(localized: "They use macOS's own tools and don't touch your files.")
            : String(localized: "They use macOS's own tools and don't touch your files. macOS asks once for an administrator password.")
    }
}

/// One task: a box to tick it, what it does, and how it went.
private struct MaintenanceRow: View {
    let task: MaintenanceTask
    @Binding var isChosen: Bool
    let isRunning: Bool
    let outcome: MaintenanceModel.Outcome?
    let lastRun: Date?

    var body: some View {
        HStack(alignment: .top, spacing: Design.spacingM) {
            Toggle(isOn: $isChosen) { Text(task.title) }
                .toggleStyle(.checkbox)
                .labelsHidden()
            Image(systemName: task.systemImage)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 24)
                .symbolEffect(.pulse, isActive: isRunning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Design.spacingS) {
                    Text(task.title)
                    if task.needsAdmin {
                        Image(systemName: "lock.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Needs an administrator password")
                            .accessibilityLabel("Needs an administrator password")
                    }
                }
                Text(task.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                status
                    .font(.caption)
            }
            Spacer(minLength: 0)
            if isRunning {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.vertical, Design.spacingXS)
    }

    @ViewBuilder
    private var status: some View {
        if let outcome {
            Label(outcome.text, systemImage: outcome.worked ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(outcome.worked ? .green : .orange)
        } else if let lastRun {
            Text("Last run \(lastRun.formatted(.relative(presentation: .named)))")
                .foregroundStyle(.secondary)
        } else {
            Text("Not run yet")
                .foregroundStyle(.tertiary)
        }
    }
}
