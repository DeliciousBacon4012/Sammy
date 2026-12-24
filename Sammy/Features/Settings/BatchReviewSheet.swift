import SwiftUI
import UniformTypeIdentifiers

/// A batch of setting changes, shown before any is made: what each is now and what it becomes,
/// each with a checkbox, and which need a password or a restart.
struct BatchReviewSheet: View {
    @Bindable var model: SettingsModel
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        if let review = model.review {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: Design.spacingXS) {
                    Text(review.title)
                        .font(.title2.weight(.semibold))
                    Text(review.message)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Design.spacingL)
                List {
                    ForEach(Category.allCases.filter { category in review.changes.contains { $0.setting.category == category } }, id: \.self) { category in
                        Section(category.title) {
                            ForEach(review.changes.filter { $0.setting.category == category }) { change in
                                BatchReviewRow(change: change, now: now(change.setting), isChosen: chosen(change.id))
                            }
                        }
                    }
                }
                .listStyle(.inset)
                HStack(spacing: Design.spacingS) {
                    Text(footnote(review))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Design.spacingS)
                    Button("Cancel", role: .cancel) { model.review = nil }
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(.glass)
                    Button(review.chosen.count == 1 ? String(localized: "Apply 1 Change") : String(localized: "Apply \(review.chosen.count) Changes")) {
                        Task { await model.applyReview(undoManager: undoManager) }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(review.chosen.isEmpty)
                    .buttonStyle(.glassProminent)
                }
                .padding(Design.spacingL)
            }
            .frame(width: 580, height: 560)
        }
    }

    private func chosen(_ id: String) -> Binding<Bool> {
        Binding {
            model.review?.chosen.contains(id) ?? false
        } set: { isOn in
            if isOn { model.review?.chosen.insert(id) } else { model.review?.chosen.remove(id) }
        }
    }

    /// What the Mac has now, in the same words as the row.
    private func now(_ setting: Setting) -> String {
        switch model.reading(of: setting) {
        case .value(let value, _): ValueLabel.text(value, for: setting)
        case .notSet: setting.macDefault.map { ValueLabel.text($0, for: setting) } ?? String(localized: "Not set")
        default: String(localized: "Unknown")
        }
    }

    /// How the ticked changes will go: a password once, and a restart for some.
    private func footnote(_ review: SettingsModel.BatchReview) -> String {
        let chosen = review.chosenChanges
        let restart = chosen.filter(\.setting.waitsForRestart).count
        let admin = chosen.filter { !$0.setting.waitsForRestart && $0.setting.needsAdmin }.count
        var parts: [String] = []
        if admin > 0 {
            parts.append(admin == 1 ? String(localized: "1 needs your administrator password.") : String(localized: "\(admin) need your administrator password, asked once."))
        }
        if restart > 0 {
            parts.append(restart == 1 ? String(localized: "1 waits for a restart.") : String(localized: "\(restart) wait for a restart."))
        }
        return parts.isEmpty ? String(localized: "All apply at once.") : parts.joined(separator: " ")
    }
}

/// One change: a checkbox with the setting's name, and what it is now beside what it becomes.
private struct BatchReviewRow: View {
    let change: SettingsModel.ProposedChange
    let now: String
    @Binding var isChosen: Bool

    var body: some View {
        HStack(spacing: Design.spacingS) {
            Toggle(isOn: $isChosen) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(change.setting.title)
                    Text("\(now) → \(ValueLabel.text(change.value, for: change.setting))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)
            Spacer(minLength: Design.spacingXS)
            if change.setting.waitsForRestart {
                Image(systemName: "restart.circle")
                    .foregroundStyle(.secondary)
                    .help("Waits for a restart, since it can break things")
                    .accessibilityLabel("Waits for a restart")
            } else if change.setting.needsAdmin {
                Image(systemName: "lock")
                    .foregroundStyle(.secondary)
                    .help("Needs your administrator password")
                    .accessibilityLabel("Needs your administrator password")
            }
        }
    }
}

/// A profile as a file for the save panel.
nonisolated struct ProfileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(profile: Profile) {
        data = (try? profile.data()) ?? Data()
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
