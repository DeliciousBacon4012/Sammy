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
                        UpdateAppRow(app: app) {
                            if case .available(let item) = status {
                                Text("\(app.app.version ?? app.bundleVersion) → \(item.displayVersion) · \(app.feed.host() ?? "")")
                            } else {
                                Text(app.feed.host() ?? app.feed.absoluteString)
                            }
                        } trailing: {
                            StatusCapsule(status: status)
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
                        CaskRow(cask: cask)
                    }
                } header: {
                    Text("Apps Installed with Homebrew")
                } footer: {
                    Text("From Homebrew's own list as of its last update. Sammy doesn't update Homebrew or send it anything.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .task { if model.apps == nil { model.findApps() } }
    }
}

/// An app's icon and name, a line under it, and something on the right.
private struct UpdateAppRow<Detail: View, Trailing: View>: View {
    let app: SparkleApp
    @ViewBuilder let detail: Detail
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: Design.spacingS) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.app.url.path))
                .resizable()
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.app.name)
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
                Text("\(cask.installed) → \(cask.current)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Design.spacingS)
            Text("\(cask.current) Available")
                .font(.caption)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(.quaternary, in: .capsule)
                .foregroundStyle(.tint)
        }
    }
}

/// What a check found for one app, or nothing before a check.
private struct StatusCapsule: View {
    let status: UpdatesModel.Status?

    var body: some View {
        switch status {
        case nil:
            EmptyView()
        case .upToDate:
            capsule("Up to Date", help: nil)
        case .available(let item):
            capsule("\(item.displayVersion) Available", help: nil)
                .foregroundStyle(.tint)
        case .failed(let reason):
            capsule("Couldn't Check", help: reason)
        }
    }

    private func capsule(_ text: LocalizedStringKey, help: String?) -> some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(.quaternary, in: .capsule)
            .help(help ?? "")
    }
}
