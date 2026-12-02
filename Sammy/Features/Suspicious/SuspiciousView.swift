import AppKit
import SwiftUI

/// Security › Suspicious Items: startup items, apps, browser extensions, profiles, and
/// settings that break a fixed rule, each naming the rules it broke. Nothing is changed here.
struct SuspiciousView: View {
    @Bindable var model: SuspiciousModel
    let virusTotal: VirusTotalModel
    let explain: ExplainModel
    let quarantine: QuarantineModel
    @State private var sending: URL?
    @State private var quarantining: QuarantineTarget?
    @Namespace private var glass

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.hasScanned { bar }
            }
            .animation(.response, value: model.findings)
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    QuarantineToolbarButton(model: quarantine)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await model.scan() }
                    } label: {
                        Label("Scan Again", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r")
                    .disabled(model.isScanning)
                    .help("Check everything again (⌘R)")
                }
            }
            .startOnce(unless: model.hasScanned) { await model.scan() }
            .virusTotalUploadDialog($sending, model: virusTotal)
            .quarantineDialog($quarantining, model: quarantine) { model.forget(inside: $0.item) }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasScanned {
            ProgressView("Checking Startup Items, Apps, Extensions, and Settings…")
        } else if model.findings.isEmpty {
            ContentUnavailableView {
                Label("Nothing Suspicious", systemImage: "checkmark.shield")
                    .bounceOnAppear()
            } description: {
                Text(model.missedStartupItems
                    ? "Apps, extensions, and settings pass every rule. macOS didn't give Sammy its list of startup items, so they weren't checked."
                    : "Startup items, scheduled jobs, shell files, apps, extensions, browsers, profiles, and settings pass every rule.")
            }
        } else {
            List {
                ForEach(model.sections, id: \.source) { section in
                    Section {
                        ForEach(section.findings) { finding in
                            SuspiciousRow(finding: finding, virusTotal: virusTotal, explain: explain, quarantineItem: quarantineURL(for: finding).flatMap(quarantine.item(for:))) {
                                sending = $0
                            } onQuarantine: {
                                guard let url = quarantineURL(for: finding) else { return }
                                quarantining = QuarantineTarget(url: url, item: quarantine.item(for: url) ?? url,
                                                                reason: finding.rules.map(\.title).joined(separator: ", "), finding: finding.id)
                            }
                        }
                    } header: {
                        Text(Self.title(section.source))
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: model.isScanning)
                    .glassEffectID("summary", in: glass)
                Spacer(minLength: Design.spacingS)
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    static func title(_ source: SuspiciousFinding.Source) -> String {
        switch source {
        case .startupItem: String(localized: "Startup Items")
        case .scheduled: String(localized: "Scheduled Jobs & Shell")
        case .app: String(localized: "Apps")
        case .systemAddOn: String(localized: "Extensions & Plug-ins")
        case .browserExtension: String(localized: "Browser Extensions")
        case .browserSetting: String(localized: "Browser Settings")
        case .profile: String(localized: "Configuration Profiles")
        case .setting: String(localized: "Settings")
        }
    }

    private var summary: String {
        if model.isScanning { return String(localized: "Checking…") }
        let count = model.findings.count == 1 ? String(localized: "1 finding") : String(localized: "\(model.findings.count) findings")
        let serious = model.seriousCount
        guard serious > 0 else { return count }
        return count + " · " + (serious == 1 ? String(localized: "1 worth a look") : String(localized: "\(serious) worth a look"))
    }

    /// What quarantining a finding moves: a startup item's program or plist, or an app. Settings,
    /// profiles, and extensions are changed elsewhere.
    private func quarantineURL(for finding: SuspiciousFinding) -> URL? {
        guard finding.source == .startupItem || finding.source == .app || finding.id.hasPrefix("authPlugin ") else { return nil }
        let url = finding.program ?? finding.url
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private var subtitle: String {
        guard model.hasScanned, let last = model.lastScanned else { return String(localized: "Checking…") }
        return String(localized: "Checked \(last.formatted(date: .omitted, time: .shortened))")
    }
}

/// One finding: its icon and name, the rules it broke, and where it is. Hovering a rule
/// says why it matters.
struct SuspiciousRow: View {
    let finding: SuspiciousFinding
    let virusTotal: VirusTotalModel
    let explain: ExplainModel
    /// What Quarantine… would move, when it can.
    let quarantineItem: URL?
    /// Asks to send this file to VirusTotal.
    let onUpload: (URL) -> Void
    let onQuarantine: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.spacingS) {
            icon
                .frame(width: 20, height: 20)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(finding.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let caption {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack(spacing: Design.spacingXS) {
                    ForEach(finding.rules, id: \.self) { rule in
                        Badge(rule.title, color: rule.isSerious ? .orange : nil)
                            .help(rule.detail)
                    }
                    if let file {
                        VirusTotalCapsule(model: virusTotal, file: file)
                    }
                }
                ExplanationText(model: explain, id: finding.id)
            }
            Spacer(minLength: Design.spacingXS)
            if finding.isSerious {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("Worth a look")
                    .accessibilityLabel("Worth a look")
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .contextMenu {
            if let url = finding.url, FileManager.default.fileExists(atPath: url.path) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            if let detail = finding.detail {
                Button(detail.hasPrefix("/") || detail.hasPrefix("~") ? "Copy Path" : "Copy Value") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(detail, forType: .string)
                }
            }
            if let file {
                Divider()
                VirusTotalMenuItems(model: virusTotal, file: file) { onUpload(file) }
            }
            ExplainMenuItem(model: explain, id: finding.id) { FindingExplainer.prompt(for: finding) }
            if let settings {
                Divider()
                Button(settings.title) { NSWorkspace.shared.open(settings.url) }
            }
            if let quarantineItem {
                Divider()
                Button(String(localized: "Quarantine \(quarantineItem.lastPathComponent)…"), action: onQuarantine)
            }
        }
    }

    /// The program VirusTotal checks: an app's main program, or the startup item's.
    private var file: URL? {
        finding.program.map(VirusTotalModel.program(for:))
    }

    /// Who signed it and where it is.
    private var caption: String? {
        let parts = [finding.developer, finding.detail].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Where macOS lets you change it.
    private var settings: (title: String, url: URL)? {
        let pane: (String, String)? = switch finding.source {
        case .startupItem: (String(localized: "Open Login Items Settings"), "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
        case .profile: (String(localized: "Open Device Management Settings"), "x-apple.systempreferences:com.apple.Profiles-Settings.extension")
        case .setting where finding.id == "proxy": (String(localized: "Open Network Settings"), "x-apple.systempreferences:com.apple.Network-Settings.extension")
        case .setting where finding.id == "managed": (String(localized: "Open Device Management Settings"), "x-apple.systempreferences:com.apple.Profiles-Settings.extension")
        case .setting where finding.id.hasPrefix("dns "): (String(localized: "Open Network Settings"), "x-apple.systempreferences:com.apple.Network-Settings.extension")
        case .systemAddOn where finding.id.hasPrefix("sysext "): (String(localized: "Open Login Items & Extensions Settings"), "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
        default: nil
        }
        return pane.flatMap { title, link in URL(string: link).map { (title, $0) } }
    }

    @ViewBuilder
    private var icon: some View {
        if let url = finding.url, finding.source == .app || url.pathExtension == "app", FileManager.default.fileExists(atPath: url.path) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
        } else {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
        }
    }

    private var symbol: String {
        switch finding.source {
        case .startupItem: "gearshape.2"
        case .scheduled: finding.id.hasPrefix("shell ") ? "terminal" : "clock.arrow.circlepath"
        case .app: "app.dashed"
        case .systemAddOn: finding.id.hasPrefix("authPlugin ") ? "person.badge.key" : "puzzlepiece"
        case .browserExtension: "puzzlepiece.extension"
        case .browserSetting: "safari"
        case .profile: "person.badge.key"
        case .setting: finding.id == "hosts" ? "doc.text" : finding.id.hasPrefix("certificate ") ? "checkmark.seal" : "network"
        }
    }
}
