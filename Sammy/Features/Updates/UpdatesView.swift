import AppKit
import SwiftUI

/// Clean Up › App Updates: a switch that's off until turned on, the apps that update through
/// Sparkle with the server each would ask, and, after a check, which have a newer version.
struct UpdatesView: View {
    @Bindable var model: UpdatesModel

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.isEnabled) {
                    Text("Check for Updates")
                    Text("Each check asks the app's developer for its newest version, which tells them you have the app. Sammy sends no cookies and nothing else about you.")
                }
                if model.isEnabled {
                    LabeledContent {
                        Button("Check Now") { model.check() }
                            .disabled(model.isChecking)
                            .buttonStyle(.glass)
                    } label: {
                        if model.isChecking {
                            HStack(spacing: Design.spacingS) {
                                ProgressView().controlSize(.small)
                                Text("Checking…")
                            }
                        } else if let date = model.lastChecked {
                            Text("Last checked \(date, format: .relative(presentation: .named))")
                        } else {
                            Text("Not checked yet")
                        }
                    }
                }
            }

            Section {
                if let apps = model.apps {
                    if apps.isEmpty {
                        Text("No app here updates through Sparkle.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.sorted(apps)) { app in
                        let status = model.results[app.id]
                        UpdateRow(url: app.app.url, name: app.app.name) {
                            if case .blocked(let problems)? = model.installs[app.id] {
                                Text(problems.first?.message ?? "")
                                    .foregroundStyle(.red)
                            } else if case .failed(let message)? = model.installs[app.id] {
                                Text(message)
                                    .foregroundStyle(.red)
                            } else if case .available(let item) = status {
                                Text("\(app.app.version ?? app.bundleVersion) → \(item.displayVersion) · \(app.feed.host() ?? "")")
                            } else {
                                Text(app.feed.host() ?? app.feed.absoluteString)
                            }
                        } trailing: {
                            SparkleTrailing(status: status, install: model.installs[app.id]) { quitFirst in
                                model.update(app, quitFirst: quitFirst)
                            }
                        }
                        .contextMenu {
                            if case .available(let item) = status, let notes = item.releaseNotes {
                                Button("Release Notes") { NSWorkspace.shared.open(notes) }
                            }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app.app.url]) }
                        }
                    }
                } else {
                    HStack(spacing: Design.spacingS) {
                        ProgressView().controlSize(.small)
                        Text("Finding apps…")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Apps That Update Through Sparkle")
            } footer: {
                Text("Each app names its own update server. A check reads only what the server sends back; nothing is downloaded or installed.")
                    .foregroundStyle(.secondary)
            }

            if !model.storeApps.isEmpty {
                Section {
                    ForEach(model.sortedStoreApps) { app in
                        StoreAppRow(app: app, status: model.storeResults[app.id])
                    }
                } header: {
                    Text("Apps from the App Store")
                } footer: {
                    Text("A check asks Apple's App Store for each app's newest version. Updates install from the App Store.")
                        .foregroundStyle(.secondary)
                }
            }

            if model.brewTool != nil {
                Section {
                    if !model.isEnabled {
                        Text("Turn on checking to see which apps installed with Homebrew have a newer version.")
                            .foregroundStyle(.secondary)
                    } else if model.casks == nil {
                        Text(model.isChecking ? "Asking Homebrew…" : "Not checked yet")
                            .foregroundStyle(.secondary)
                    } else if model.brewFailed {
                        Text("Homebrew didn't answer.")
                            .foregroundStyle(.secondary)
                    } else if model.casks?.isEmpty == true {
                        Text("Every app installed with Homebrew is up to date.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.casks ?? []) { cask in
                        CaskRow(cask: cask, install: model.caskInstalls[cask.id]) { model.upgrade(cask) }
                    }
                } header: {
                    Text("Apps Installed with Homebrew")
                } footer: {
                    Text("From Homebrew's own list as of its last update. Update has Homebrew download the new version, checks it like the apps above, and only then has Homebrew install it.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .task { if model.apps == nil { model.findApps() } }
    }
}

/// An app's icon and name, a line under it, and something on the right.
private struct UpdateRow<Detail: View, Trailing: View>: View {
    let url: URL
    let name: String
    @ViewBuilder let detail: Detail
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: Design.spacingS) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .lineLimit(1)
                detail
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Design.spacingS)
            trailing
        }
    }
}

/// A Homebrew cask with a newer version.
private struct CaskRow: View {
    let cask: CaskUpdate
    let install: UpdatesModel.InstallState?
    let upgrade: () -> Void

    var body: some View {
        HStack(spacing: Design.spacingS) {
            Image(systemName: "shippingbox")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(cask.token)
                    .lineLimit(1)
                switch install {
                case .blocked(let problems)?:
                    Text(problems.first?.message ?? "")
                        .font(.caption)
                        .foregroundStyle(.red)
                case .failed(let message)?:
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                default:
                    Text("\(cask.installed) → \(cask.current)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Design.spacingS)
            switch install {
            case .working?:
                HStack(spacing: Design.spacingXS) {
                    ProgressView().controlSize(.small)
                    Text("Updating…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .done(let version)?:
                StateCapsule(text: "Updated to \(version)")
            case .blocked(let problems)?:
                StateCapsule(text: "Refused", help: problems.map(\.message).joined(separator: "\n"))
            case .failed(let message)?:
                StateCapsule(text: "Couldn't Update", help: message)
                Button("Try Again", action: upgrade)
                    .controlSize(.small)
                    .buttonStyle(.glass)
            case .needsQuit?, nil:
                StateCapsule(text: "\(cask.current) Available", isNew: true)
                Button("Update", action: upgrade)
                    .controlSize(.small)
                    .help("Homebrew downloads it, Sammy checks it's signed by the same developer and notarized, then Homebrew installs it.")
                    .buttonStyle(.glass)
            }
        }
    }
}

/// What a check found for one app, or nothing before a check.
private struct StatusCapsule: View {
    let status: UpdatesModel.Status?

    var body: some View {
        switch status {
        case nil: EmptyView()
        case .upToDate: StateCapsule(text: "Up to Date")
        case .available(let item): StateCapsule(text: "\(item.displayVersion) Available", isNew: true)
        case .failed(let reason): StateCapsule(text: "Couldn't Check", help: reason)
        }
    }
}

/// What a Sparkle app's row shows on the right: its status and Update, or how updating went.
private struct SparkleTrailing: View {
    let status: UpdatesModel.Status?
    let install: UpdatesModel.InstallState?
    let update: (Bool) -> Void

    var body: some View {
        switch install {
        case .working?:
            HStack(spacing: Design.spacingXS) {
                ProgressView().controlSize(.small)
                Text("Updating…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .needsQuit?:
            Button("Quit and Update") { update(true) }
                .controlSize(.small)
                .help("The app is open. It's asked to quit, so it can ask to save, and opens again after.")
                .buttonStyle(.glass)
        case .done(let version)?:
            StateCapsule(text: "Updated to \(version)")
        case .blocked(let problems)?:
            StateCapsule(text: "Refused", help: problems.map(\.message).joined(separator: "\n"))
        case .failed(let message)?:
            HStack(spacing: Design.spacingS) {
                StateCapsule(text: "Couldn't Update", help: message)
                Button("Try Again") { update(false) }
                    .controlSize(.small)
                    .buttonStyle(.glass)
            }
        case nil:
            HStack(spacing: Design.spacingS) {
                StatusCapsule(status: status)
                if case .available = status {
                    Button("Update") { update(false) }
                        .controlSize(.small)
                        .buttonStyle(.glass)
                }
            }
        }
    }
}

/// An App Store app, what the App Store has, and the way to its page there.
private struct StoreAppRow: View {
    let app: StoreApp
    let status: UpdatesModel.StoreStatus?

    var body: some View {
        UpdateRow(url: app.app.url, name: app.app.name) {
            if case .available(let release) = status {
                Text("\(app.app.version ?? "") → \(release.version) · App Store")
            } else {
                Text(app.app.version.map { String(localized: "\($0) · App Store") } ?? String(localized: "App Store"))
            }
        } trailing: {
            switch status {
            case nil: EmptyView()
            case .upToDate: StateCapsule(text: "Up to Date")
            case .available(let release): StateCapsule(text: "\(release.version) Available", isNew: true)
            case .notListed: StateCapsule(text: "Not Listed", help: String(localized: "The App Store here doesn't list it anymore, or sells it in another region."))
            case .failed(let reason): StateCapsule(text: "Couldn't Check", help: reason)
            }
        }
        .contextMenu {
            if case .available(let release) = status {
                Button("Open in App Store") { NSWorkspace.shared.open(release.storeURL) }
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app.app.url]) }
        }
    }
}

/// A small capsule with a word or two about an app's state.
private struct StateCapsule: View {
    let text: LocalizedStringKey
    var help: String?
    var isNew = false

    var body: some View {
        Badge(text, color: isNew ? .accentColor : nil)
            .help(help ?? "")
    }
}
