import SwiftUI

/// Asks for settings in plain words from the search field, and opens the review sheet with
/// what Apple Intelligence picked.
@Observable
final class AskSammy {
    enum State: Equatable {
        case idle
        case working
        /// Why there's nothing to review, for this request.
        case nothing(String)
        /// The Mac already does what was asked.
        case already(String)
        case failed(String)
    }

    private(set) var state: State = .idle

    @ObservationIgnored private let picker: any ChangePicking
    @ObservationIgnored private let readAvailability: () -> FindingExplainer.Availability
    @ObservationIgnored private var task: Task<Void, Never>?

    init(picker: any ChangePicking = OnDevicePicker(), availability: @escaping () -> FindingExplainer.Availability = { FindingExplainer.availability }) {
        self.picker = picker
        readAvailability = availability
    }

    /// Two words or more read as a request. One word is a search.
    func canAsk(_ text: String) -> Bool {
        text.split(whereSeparator: \.isWhitespace).count >= 2 && readAvailability() == .available
    }

    func ask(_ request: String, in model: SettingsModel) {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canAsk(request), model.hasRead else { return }
        task?.cancel()
        state = .working
        task = Task {
            let changes = await Self.possibleChanges(for: request, in: model.askable)
            do {
                let picked = changes.isEmpty ? [] : try await picker.pick(for: request, from: changes.map(\.text))
                guard !Task.isCancelled else { return }
                // One value for each setting, the first picked.
                var seen: Set<String> = []
                let answer = picked.filter(changes.indices.contains).map { changes[$0] }.filter { seen.insert($0.change.id).inserted }
                let chosen = answer.filter { !$0.isAlready }.map(\.change)
                state = !chosen.isEmpty ? .idle : answer.isEmpty ? .nothing(request) : .already(request)
                if !chosen.isEmpty { model.reviewAnswer(chosen, to: request) }
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed(request)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        state = .idle
    }

    /// Waits for the answer, for tests and debug commands.
    func waitUntilDone() async { await task?.value }

    struct Option: Sendable {
        let change: SettingsModel.ProposedChange
        let text: String
        let isAlready: Bool
    }

    /// Every change the settings closest to the request could make on this Mac.
    @concurrent
    nonisolated private static func possibleChanges(for request: String, in settings: [(setting: Setting, now: Value?)]) async -> [Option] {
        let close = SettingFinder.closest(to: request, in: settings.map(\.setting))
        let options = close.flatMap { setting in
            let now = settings.first { $0.setting.id == setting.id }?.now
            return SettingFinder.values(for: setting).map { value in
                Option(change: .init(setting: setting, value: value), text: SettingFinder.text(value, for: setting, now: now), isAlready: now?.matches(value) == true)
            }
        }
        return Array(options.prefix(SettingFinder.mostOptions))
    }
}

/// The row above search results that asks, says it's thinking, or says nothing fits.
struct AskSammyRow: View {
    let ask: AskSammy
    let model: SettingsModel

    var body: some View {
        HStack(spacing: Design.spacingM) {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ask Sammy")
                    Text(ask.detail(for: model.searchText))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "apple.intelligence")
            }
            Spacer()
            if ask.state == .working {
                ProgressView().controlSize(.small)
                Button("Stop") { ask.cancel() }
                    .buttonStyle(.glass)
            } else {
                Button("Ask") { ask.ask(model.searchText, in: model) }
                    .buttonStyle(.glass)
            }
        }
        .padding(.vertical, Design.spacingXS)
    }

}

/// The same, on its own, when no setting has the words typed.
struct AskSammyPage: View {
    let ask: AskSammy
    let model: SettingsModel

    var body: some View {
        ContentUnavailableView {
            Label("Ask Sammy", systemImage: "apple.intelligence")
        } description: {
            Text(ask.detail(for: model.searchText))
        } actions: {
            if ask.state == .working {
                ProgressView().controlSize(.small)
                Button("Stop") { ask.cancel() }
                    .buttonStyle(.glass)
            } else {
                Button("Ask") { ask.ask(model.searchText, in: model) }
                    .buttonStyle(.glassProminent)
            }
        }
    }
}

extension AskSammy {
    /// What asking does, or how the last request like this went.
    func detail(for text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return switch state {
        case .working: String(localized: "Finding the right settings…")
        case .nothing(let request) where request == text:
            String(localized: "No setting here does that. Try other words.")
        case .already(let request) where request == text:
            String(localized: "Your Mac is already set that way.")
        case .failed(let request) where request == text:
            String(localized: "Apple Intelligence couldn't answer. Try again.")
        default: String(localized: "Finds the settings for “\(text)” and shows them before anything changes.")
        }
    }
}
