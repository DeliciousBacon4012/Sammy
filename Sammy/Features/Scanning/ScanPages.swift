import SwiftUI

/// A scan going on, the same on every page that scans: what it's doing, how far along it is,
/// what it has seen, and Stop (⌘.).
struct ScanProgressPage: View {
    let title: LocalizedStringKey
    let systemImage: String
    /// From 0 to 1, or nil while there's no telling.
    var fraction: Double?
    let detail: String
    /// The file it's on.
    var current: String?
    let stop: () -> Void

    var body: some View {
        VStack(spacing: Design.spacingL) {
            Image(systemName: systemImage)
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(.tint)
                .symbolEffect(.breathe)
                .accessibilityHidden(true)
            Text(title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            VStack(spacing: Design.spacingS) {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .accessibilityLabel(Text(title))
                Text(line)
                    .rollingNumber(line)
                    .foregroundStyle(.secondary)
                if let current {
                    Text(current)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(width: 340)
            Button("Stop", action: stop)
                .buttonStyle(.glass)
                .controlSize(.large)
                .keyboardShortcut(".", modifiers: .command)
                .help("Stop (⌘.)")
        }
        .padding(Design.spacingXL)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var line: String {
        guard let fraction else { return detail }
        return "\(fraction.formatted(.percent.precision(.fractionLength(0)))) · \(detail)"
    }
}

/// One figure behind a scan's answer, with more in its tooltip.
struct ScanFigure: Identifiable {
    let value: Int
    let label: String
    var help: String?

    var id: String { label }
}

/// A scan that's done with nothing to list: the answer in one line, the figures behind it, and
/// one thing to do next.
struct ScanResultPage<Actions: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    var tint = Color.green
    let caption: String
    var figures: [ScanFigure] = []
    /// Small print under the figures.
    var note: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: Design.spacingL) {
            Image(systemName: systemImage)
                .font(.system(size: 60, weight: .light))
                .foregroundStyle(tint)
                .bounceOnAppear()
                .accessibilityHidden(true)
            VStack(spacing: Design.spacingXS) {
                Text(title)
                    .font(.title.bold())
                Text(caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if !figures.isEmpty {
                HStack(spacing: Design.spacingL) {
                    ForEach(figures) { figure in
                        if figure.id != figures.first?.id { Divider() }
                        VStack(spacing: 2) {
                            Text(figure.value.formatted())
                                .font(.title2.weight(.semibold))
                                .rollingNumber(figure.value)
                            Text(figure.label)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .help(figure.help ?? "")
                    }
                }
                .fixedSize()
                .padding(.vertical, Design.spacingXS)
            }
            actions
                .controlSize(.large)
            if let note {
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
        }
        .padding(Design.spacingXL)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Over a list from the last scan while a new one runs: how far it has got, and Stop.
struct ScanningAgainBar: View {
    let text: String
    let stop: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: text, isBusy: true)
                Spacer(minLength: Design.spacingS)
                Button("Stop", action: stop)
                    .buttonStyle(.glass)
                    .keyboardShortcut(".", modifiers: .command)
                    .help("Stop, and keep this list (⌘.)")
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }
}

extension Date {
    /// When a scan ran, as in "Just now", "5 minutes ago", or "Yesterday".
    var whenScanned: String {
        if Date.now.timeIntervalSince(self) < 60 { return String(localized: "Just now") }
        return formatted(Date.RelativeFormatStyle(presentation: .named, unitsStyle: .wide, capitalizationContext: .beginningOfSentence))
    }
}

extension WalkProgress.Tally {
    var line: String { String(localized: "\(files.formatted()) files · \(bytes.formatted(.byteCount(style: .file)))") }
}
