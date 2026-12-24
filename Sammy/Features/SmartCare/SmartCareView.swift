import SwiftUI

/// Smart Care: a big Scan button, then a glass card for each check with Review and, for
/// Cleanup, Run.
struct SmartCareView: View {
    let model: SmartCareModel
    /// Opens a card's page in the sidebar.
    let open: (SettingsModel.SidebarItem) -> Void
    @State private var confirmsClean = false

    var body: some View {
        ScrollView {
            VStack(spacing: Design.spacingXL) {
                header
                if model.isScanning || model.hasScanned {
                    GlassEffectContainer(spacing: Design.spacingM) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: Design.spacingM)], spacing: Design.spacingM) {
                            ForEach(SmartCareModel.Card.allCases) { card in
                                SmartCareCard(
                                    card: card,
                                    result: model.isBusy(card) ? nil : model.result(card),
                                    canRun: model.canRun(card),
                                    isRunning: card == .cleanup && model.isCleaning,
                                    review: { open(model.page(card)) },
                                    run: { confirmsClean = true }
                                )
                            }
                        }
                    }
                }
            }
            .padding(Design.spacingXL)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await model.scan() }
                } label: {
                    Label("Scan Again", systemImage: "arrow.clockwise")
                }
                .help("Scan again (⌘R)")
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.isScanning || !model.hasScanned)
            }
        }
        .confirmationDialog(model.junk.chosen.count == 1 ? "Move 1 junk item to the Trash?" : "Move \(model.junk.chosen.count) junk items to the Trash?", isPresented: $confirmsClean) {
            Button("Move to Trash", role: .destructive) { Task { await model.clean() } }
        } message: {
            Text("\(SmartCareModel.format(model.junk.chosenSize)) of caches, logs, and installers. Apps make their caches again. You can put everything back from Removed.")
        }
    }

    private var header: some View {
        VStack(spacing: Design.spacingM) {
            Button {
                Task { await model.scan() }
            } label: {
                ZStack {
                    if model.isScanning {
                        ProgressView().controlSize(.large)
                    } else {
                        VStack(spacing: Design.spacingXS) {
                            Image(systemName: model.hasScanned && model.lookCount == 0 ? "checkmark" : "sparkle.magnifyingglass")
                                .font(.system(size: 38, weight: .medium))
                                .contentTransition(.symbolEffect(.replace))
                            Text("Scan")
                                .font(.headline)
                        }
                    }
                }
                .frame(width: 120, height: 120)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.circle)
            .disabled(model.isScanning)
            .accessibilityLabel(model.isScanning ? "Scanning" : model.hasScanned ? "Scan Again" : "Scan")
            Text(title)
                .font(.title.bold())
                .rollingNumber(title)
            Text(caption)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
        }
        .padding(.top, Design.spacingL)
    }

    private var title: String {
        if model.isScanning { return String(localized: "Scanning…") }
        guard model.hasScanned else { return String(localized: "Smart Care") }
        return model.verdict
    }

    private var caption: String {
        if model.isScanning { return String(localized: "Looking for junk, leftovers, big files, copies, and anything suspicious, all at once.") }
        guard model.hasScanned else { return String(localized: "One scan for junk, leftovers, big files, copies, upkeep, and anything suspicious. Nothing changes until you choose.") }
        guard model.lookCount > 0 else { return String(localized: "Nothing to clean up, and nothing that needs a look.") }
        return model.canRun(.cleanup)
            ? String(localized: "Review a card to choose for yourself, or Run to move the ticked junk to the Trash.")
            : String(localized: "Review a card to see what it found and choose for yourself.")
    }

    private var subtitle: String {
        if model.isScanning { return String(localized: "Scanning…") }
        return model.hasScanned ? String(localized: "\(model.lookCount) to look at") : String(localized: "Not scanned yet")
    }
}

/// One check: what it looks at, what it found, and Review (and Run for Cleanup).
private struct SmartCareCard: View {
    let card: SmartCareModel.Card
    let result: SmartCareModel.Result?
    let canRun: Bool
    let isRunning: Bool
    let review: () -> Void
    let run: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Design.spacingS) {
            HStack {
                Image(systemName: card.systemImage)
                    .font(.title2)
                    .foregroundStyle(result?.needsLook == true ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .symbolEffect(.bounce, value: result?.headline)
                    .accessibilityHidden(true)
                Text(card.title)
                    .font(.headline)
                Spacer()
                if result == nil {
                    ProgressView().controlSize(.small)
                } else if result?.needsLook == false {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel("Nothing to do")
                }
            }
            Text(result?.headline ?? String(localized: "Checking…"))
                .font(.title3.weight(.semibold))
                .rollingNumber(result?.headline)
            Text(result?.detail ?? " ")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(3, reservesSpace: true)
            HStack {
                Button("Review", action: review)
                    .buttonStyle(.glass)
                    .disabled(result == nil)
                if card == .cleanup {
                    Button(action: run) {
                        if isRunning { ProgressView().controlSize(.small) } else { Text("Run…") }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(!canRun)
                }
            }
        }
        .padding(Design.spacingL)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: Design.radiusL))
    }
}
