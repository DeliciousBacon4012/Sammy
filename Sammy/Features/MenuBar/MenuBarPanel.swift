import AppKit
import SwiftUI

/// The panel under Sammy's menu bar icon: changes that wait, the newest change to undo, how
/// many settings differ from the suggestions, and the way into Sammy. It shows only what's
/// there, so a quiet Mac gets a short panel.
struct MenuBarPanel: View {
    let model: SettingsModel
    let orphans: OrphansModel
    let lockDown: LockDownModel
    let updater: Updater
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage(AppPreference.readsWhenActive) private var readsWhenActive = true

    var body: some View {
        VStack(alignment: .leading, spacing: Design.spacingM) {
            header
            if !model.pendingAdmin.isEmpty {
                PasswordCard(model: model)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if !model.restartQueue.isEmpty {
                RestartCard(model: model) { openSammy() }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if !model.changedSince.isEmpty {
                ChangedSinceCard(model: model) {
                    model.reviewChangedSince()
                    openSammy(showing: .all)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            ForEach(orphans.newDepartures) { departure in
                DepartureCard(departure: departure) {
                    orphans.putOff([departure])
                } review: {
                    orphans.putOff([departure])
                    if orphans.hasFound { orphans.find() }
                    openSammy(showing: .orphans)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let entry = model.latestUndoable {
                LastChangeCard(model: model, entry: entry)
            }
            if model.hasRead {
                SuggestionsCard(count: model.notSuggestedCount) {
                    model.showNotSuggested()
                    openSammy()
                }
            }
            Button {
                Task { await lockDown.lockDown() }
            } label: {
                Label("Lock Down", systemImage: "lock.fill")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .disabled(lockDown.isRunning || lockDown.steps.isEmpty)
            .help("Run Lock Down's steps now")
                .buttonStyle(.glass)
            // Only while a newer version waits: Sparkle leaves saying so to this panel.
            if updater.waitingVersion != nil {
                CheckForUpdatesButton(updater: updater, showsSymbol: true)
                    .buttonStyle(.glassProminent)
            }
            Divider()
            footer
        }
        .padding(Design.spacingL)
        .frame(width: 340)
        .capsuleControls()
        .animation(.panel, value: model.pendingAdmin)
        .animation(.panel, value: model.restartQueue)
        .animation(.panel, value: model.changedSince)
        .animation(.panel, value: model.latestUndoable?.id)
        .animation(.panel, value: orphans.newDepartures)
        // Counts come from a fresh read, as the main window does when it comes forward.
        .task { if readsWhenActive { await model.refresh() } }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: Design.spacingM) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sammy")
                    .font(.headline)
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .rollingNumber(status)
            }
            Spacer()
            Button {
                Task { await model.refresh() }
            } label: {
                Label("Read Again", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .disabled(model.isReading)
            .help("Read every setting again")
                .buttonStyle(.glass)
        }
        .accessibilityElement(children: .contain)
    }

    private var status: String {
        // Changes and removed apps' files alike.
        let waiting = model.waitingCount + orphans.newDepartures.count
        let state = if model.isReading && !model.hasRead {
            String(localized: "Reading your settings…")
        } else if waiting == 0 {
            String(localized: "Nothing waiting")
        } else if waiting == 1 {
            String(localized: "1 item waiting")
        } else {
            String(localized: "\(waiting) items waiting")
        }
        return model.isDryRun ? String(localized: "Dry Run · \(state)") : state
    }

    private var footer: some View {
        HStack(spacing: Design.spacingS) {
            Button("Open Sammy") { openSammy() }
                .buttonStyle(.glass)
            Spacer()
            Button("Settings…") {
                NSApp.activate()
                openSettings()
            }
            .keyboardShortcut(",")
                .buttonStyle(.glass)
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
                .buttonStyle(.glass)
        }
    }

    /// Brings the main window forward, which also closes this panel. Waiting changes show in
    /// the settings list, so a tool gives way to it unless one is asked for.
    private func openSammy(showing item: SettingsModel.SidebarItem? = nil) {
        if let item {
            model.selection = item
        } else if model.selection.isTool {
            model.selection = .all
        }
        openWindow(id: "main")
        NSApp.activate()
    }
}

/// A rounded group in the panel: a symbol, what it's about, and its buttons along the bottom,
/// where titles keep the full width.
private struct Card<Actions: View>: View {
    let title: String
    let detail: String?
    let symbol: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: Design.spacingS) {
            text
            HStack(spacing: Design.spacingS) {
                Spacer()
                actions
            }
        }
        .padding(Design.spacingM)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: Design.radiusM))
        .accessibilityElement(children: .contain)
    }

    private var text: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .fontWeight(.medium)
                if let detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct PasswordCard: View {
    let model: SettingsModel

    var body: some View {
        Card(
            title: model.pendingAdmin.count == 1
                ? String(localized: "1 change needs a password")
                : String(localized: "\(model.pendingAdmin.count) changes need a password"),
            detail: model.titles(of: model.pendingAdmin),
            symbol: "lock"
        ) {
            Button("Discard") { model.discardPending() }
                .disabled(model.isApplyingAdmin)
                .buttonStyle(.glass)
            Button {
                Task { await model.applyPending(undoManager: nil) }
            } label: {
                if model.isApplyingAdmin {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Apply…")
                }
            }
            .buttonStyle(.glassProminent)
            .disabled(model.isApplyingAdmin)
        }
    }
}

/// Restarting stays in the main window, where its confirmation and the full list are.
private struct RestartCard: View {
    let model: SettingsModel
    let review: () -> Void

    var body: some View {
        Card(
            title: model.restartQueue.count == 1
                ? String(localized: "1 change waits for a restart")
                : String(localized: "\(model.restartQueue.count) changes wait for a restart"),
            detail: model.titles(of: model.restartQueue),
            symbol: "restart.circle"
        ) {
            Button("Discard") { model.discardRestartQueue() }
                .disabled(model.isApplyingAdmin)
                .buttonStyle(.glass)
            Button("Review…", action: review)
                .buttonStyle(.glass)
        }
    }
}

/// Settings that lost the value Sammy gave them.
private struct ChangedSinceCard: View {
    let model: SettingsModel
    let review: () -> Void

    var body: some View {
        Card(
            title: model.changedSince.count == 1
                ? String(localized: "1 setting isn't how you set it")
                : String(localized: "\(model.changedSince.count) settings aren't how you set them"),
            detail: model.changedSince.map(\.setting.title).formatted(.list(type: .and)),
            symbol: "arrow.uturn.backward"
        ) {
            Button("Leave as Is") { model.leaveAsIs() }
                .buttonStyle(.glass)
            Button("Apply Again…", action: review)
                .buttonStyle(.glass)
        }
    }
}

/// An app the user removed that left files behind.
private struct DepartureCard: View {
    let departure: Departure
    let putOff: () -> Void
    let review: () -> Void

    var body: some View {
        Card(
            title: departure.fileCount == 1
                ? String(localized: "\(departure.identity.name) left 1 file behind")
                : String(localized: "\(departure.identity.name) left \(departure.fileCount) files behind"),
            detail: String(localized: "Removed \(departure.date.formatted(.relative(presentation: .named)))"),
            symbol: "trash"
        ) {
            Button("Not Now", action: putOff)
                .buttonStyle(.glass)
            Button("Review…", action: review)
                .buttonStyle(.glass)
        }
    }
}

private struct LastChangeCard: View {
    let model: SettingsModel
    let entry: HistoryEntry

    var body: some View {
        Card(
            title: model.setting(for: entry)?.title ?? entry.settingID,
            detail: String(localized: "Last change: \(entry.summary), \(entry.date.formatted(.relative(presentation: .named)))"),
            symbol: "clock.arrow.circlepath"
        ) {
            Button("Undo") { Task { await model.undo(entry) } }
                .buttonStyle(.glass)
        }
    }
}

private struct SuggestionsCard: View {
    let count: Int
    let show: () -> Void

    var body: some View {
        if count == 0 {
            Label("Every setting is set as suggested.", systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
                .padding(.horizontal, Design.spacingM)
        } else {
            Card(
                title: count == 1
                    ? String(localized: "1 setting isn't set as suggested")
                    : String(localized: "\(count) settings aren't set as suggested"),
                detail: nil,
                symbol: "checklist"
            ) {
                Button("Show", action: show)
                    .buttonStyle(.glass)
            }
        }
    }
}
