import Foundation
import Observation
import SwiftUI

/// The plain-words explanations asked for so far, by finding. Only asked from a row's menu,
/// and only when Apple Intelligence is on; the model runs on this Mac.
@Observable
final class ExplainModel {
    enum State: Equatable {
        case working
        case done(String)
        case failed
    }

    private(set) var states: [String: State] = [:]

    @ObservationIgnored private let explainer: any Explaining
    @ObservationIgnored private let readAvailability: () -> FindingExplainer.Availability
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]

    init(explainer: any Explaining = OnDeviceExplainer(), availability: @escaping () -> FindingExplainer.Availability = { FindingExplainer.availability }) {
        self.explainer = explainer
        readAvailability = availability
    }

    /// Read each time a menu opens, so turning Apple Intelligence on shows the item.
    var isAvailable: Bool { readAvailability() == .available }

    func explain(_ id: String, prompt: String) {
        guard states[id] != .working else { return }
        states[id] = .working
        tasks[id] = Task {
            let state: State
            do {
                let text = try await explainer.explain(prompt).trimmingCharacters(in: .whitespacesAndNewlines)
                state = text.isEmpty ? .failed : .done(text)
            } catch {
                state = .failed
            }
            guard !Task.isCancelled else { return }
            states[id] = state
            tasks[id] = nil
        }
    }

    func hide(_ id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        states[id] = nil
    }

    /// Waits for the explanations being written, for tests and debug commands.
    func waitUntilDone() async {
        for task in tasks.values { await task.value }
    }
}

/// Stands in for the model in dry runs, so a run never depends on Apple Intelligence.
nonisolated struct DryRunExplainer: Explaining {
    func explain(_ prompt: String) async throws -> String {
        try await Task.sleep(for: .milliseconds(400))
        let item = prompt.components(separatedBy: "\n").first?.replacingOccurrences(of: "Item: ", with: "") ?? "This item"
        return "Dry run: \(item) was flagged by the rules listed above. In a real run, Apple's on-device model explains what it is and what to check, in two or three sentences."
    }
}

/// A finding's explanation under its capsules, while it's written and once it's done.
struct ExplanationText: View {
    let model: ExplainModel
    let id: String

    var body: some View {
        switch model.states[id] {
        case .working?:
            HStack(spacing: Design.spacingXS) {
                ProgressView().controlSize(.mini)
                Text("Explaining…")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.top, 2)
        case .done(let text)?:
            VStack(alignment: .leading, spacing: 2) {
                Text(text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text("Written on this Mac by Apple Intelligence, from the facts above. It can be wrong.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 4)
        case .failed?:
            Text("Apple Intelligence couldn't explain this one.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
        case nil:
            EmptyView()
        }
    }
}

/// The row menu's item: explain, or hide the explanation. Missing without Apple Intelligence.
struct ExplainMenuItem: View {
    let model: ExplainModel
    let id: String
    let prompt: () -> String

    var body: some View {
        if model.isAvailable {
            switch model.states[id] {
            case nil, .failed?:
                Button("Explain with Apple Intelligence") { model.explain(id, prompt: prompt()) }
            case .working?, .done?:
                Button("Hide Explanation") { model.hide(id) }
            }
        }
    }
}
