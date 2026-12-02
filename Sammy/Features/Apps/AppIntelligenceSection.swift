import AppKit
import SwiftUI

/// What It Does: what an app could do, read from its own files. In the app inspector, and in a
/// sheet from Processes and Listening.
struct AppIntelligenceSection: View {
    let app: URL
    @Environment(NetworkWatchModel.self) private var network: NetworkWatchModel?
    @State private var report: AppIntelligence.Report?
    @State private var talks: [NetworkWatchModel.Talk]?

    var body: some View {
        VStack(alignment: .leading, spacing: Design.spacingM) {
            HStack {
                Text("What It Does")
                    .font(.headline)
                Spacer()
                if report == nil {
                    ProgressView().controlSize(.small)
                }
            }
            if let report {
                Text(AppIntelligence.summary(report))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)

                if !report.kits.isEmpty {
                    part("Analytics and Crash Kits") {
                        FlowLayout(spacing: Design.spacingXS) {
                            ForEach(report.kits, id: \.self) { Badge($0, color: .orange) }
                        }
                    }
                }
                let tracking = report.hosts.filter(\.isTracking)
                if !tracking.isEmpty {
                    part("Analytics and Ad Servers") {
                        FlowLayout(spacing: Design.spacingXS) {
                            ForEach(tracking, id: \.self) { Badge($0.name, color: .orange) }
                        }
                    }
                }
                if let network {
                    talkedTo(network)
                }
                if !report.capabilities.isEmpty {
                    part("Its Code Can") {
                        ForEach(report.capabilities, id: \.self) { capability in
                            let kind = AppIntelligence.Capability.allCases.first { $0.title == capability }
                            Label(capability, systemImage: kind?.symbol ?? "gearshape")
                                .foregroundStyle(kind?.identifiesMac == true ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                        }
                    }
                }
                if !report.entitlements.isEmpty {
                    part(report.isSandboxed ? "macOS Lets It (Sandboxed)" : "macOS Lets It") {
                        ForEach(report.entitlements, id: \.self) { Label($0, systemImage: "checkmark.seal") }
                    }
                }
                if !report.asks.isEmpty {
                    part("What It Says It Needs") {
                        ForEach(report.asks, id: \.self) { ask in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(ask.permission).fontWeight(.medium)
                                Text(ask.reason)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                let others = report.hosts.filter { !$0.isTracking }
                if !others.isEmpty {
                    DisclosureGroup("Websites in Its Code (\(others.count))") {
                        FlowLayout(spacing: Design.spacingXS) {
                            ForEach(others, id: \.self) { Badge($0.name) }
                        }
                        .padding(.top, Design.spacingXS)
                        .textSelection(.enabled)
                    }
                    .font(.callout)
                }
                if !report.frameworks.isEmpty {
                    DisclosureGroup("Frameworks It Carries (\(report.frameworks.count))") {
                        Text(report.frameworks.formatted(.list(type: .and)))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .padding(.top, Design.spacingXS)
                    }
                    .font(.callout)
                }
                Text("Everything but Talked To is read from the app's own files, so it shows what the app could do, not what it does. Talked To comes from Network Watch, which sees which servers an app talks to and how much, but not what it sends.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(.response, value: report)
        .animation(.response, value: talks)
        .task(id: TaskKey(app: app, isWatching: network?.isOn == true)) {
            report = nil
            talks = nil
            let report = await AppIntelligenceCache.report(for: app)
            self.report = report
            if let network, network.isOn {
                await network.load()
                talks = await network.talks(for: app, codeHosts: report.allHosts)
            }
        }
    }

    private struct TaskKey: Equatable {
        var app: URL
        var isWatching: Bool
    }

    /// The servers it talked to, from Network Watch.
    @ViewBuilder
    private func talkedTo(_ network: NetworkWatchModel) -> some View {
        let title = network.historyDays == 1 ? String(localized: "Talked To Today") : String(localized: "Talked To in the Last \(network.historyDays) Days")
        part(Text(title)) {
            if !network.isOn {
                Text("Turn on Network Watch in Settings to see which servers apps talk to.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let talks, talks.isEmpty {
                Text("Nothing yet. Sammy notes each app's internet connections while it's open.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let talks {
                let tracking = talks.filter(\.isTracking)
                if !tracking.isEmpty {
                    let sent = tracking.reduce(UInt64(0)) { $0 + $1.sent }
                    Text("It sent \(Int64(clamping: sent).formatted(.byteCount(style: .file))) to analytics or ad servers.")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(talks.prefix(8)) { TalkRow(talk: $0) }
                if talks.count > 8 {
                    DisclosureGroup("\(talks.count - 8) More") {
                        ForEach(talks.dropFirst(8)) { TalkRow(talk: $0) }
                    }
                }
            }
        }
    }

    private func part(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        part(Text(title), content: content)
    }

    private func part(_ title: Text, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Design.spacingXS) {
            title
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
                .font(.callout)
        }
    }
}

/// One server an app talked to, and how much went each way.
private struct TalkRow: View {
    let talk: NetworkWatchModel.Talk

    var body: some View {
        HStack(spacing: Design.spacingS) {
            Label(talk.name, systemImage: talk.isTracking ? "chart.bar.xaxis" : "server.rack")
                .foregroundStyle(talk.isTracking ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: Design.spacingS)
            Text(Int64(clamping: talk.total).formatted(.byteCount(style: .file)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .help(help)
    }

    private var help: String {
        let sent = Int64(clamping: talk.sent).formatted(.byteCount(style: .file))
        let received = Int64(clamping: talk.received).formatted(.byteCount(style: .file))
        return String(localized: "Sent \(sent), received \(received). Last seen \(talk.lastSeen.formatted(.relative(presentation: .named))).")
    }
}

extension AppIntelligence.Capability {
    var symbol: String {
        switch self {
        case .macAddress: "network"
        case .serial, .hardwareID: "number"
        case .location: "location"
        case .keystrokes: "keyboard"
        case .screen: "rectangle.dashed.badge.record"
        case .cameraMicrophone: "video"
        case .contacts: "person.crop.circle"
        case .photos: "photo"
        case .accessibility: "accessibility"
        case .appleEvents: "applescript"
        case .runningApps: "square.stack.3d.up"
        case .loginItems: "power"
        }
    }
}

/// What It Does for a running program or a listening app, in a sheet.
struct AppIntelligenceSheet: View {
    let app: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Design.spacingL) {
                    HStack(spacing: Design.spacingM) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                            .resizable()
                            .frame(width: 48, height: 48)
                            .accessibilityHidden(true)
                        Text(FileManager.default.displayName(atPath: app.path))
                            .font(.title2.weight(.semibold))
                    }
                    AppIntelligenceSection(app: app)
                }
                .padding(Design.spacingL)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
            }
            .padding(Design.spacingL)
        }
        .frame(width: 460, height: 560)
        .capsuleControls()
    }
}

/// Lays its views out in rows, wrapping to the next row when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1] = (last.indices + [index], last.width + spacing + size.width, max(last.height, size.height))
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}
