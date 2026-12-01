import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Files › Cut Out Subject: drop photos; each gets a transparent PNG of its subject.
struct CutOutView: View {
    @Bindable var model: CutOutModel
    @State private var choosing = false
    @State private var isTargeted = false
    @Namespace private var glass

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .dropDestination(for: URL.self) { urls, _ in
                model.add(urls) > 0
            } isTargeted: { isTargeted = $0 }
            .safeAreaBar(edge: .bottom, spacing: 0) { bar }
            .animation(.response, value: model.jobs)
            .navigationSubtitle(model.jobs.isEmpty ? String(localized: "Photos") : (model.jobs.count == 1 ? String(localized: "1 file") : String(localized: "\(model.jobs.count) files")))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        choosing = true
                    } label: {
                        Label("Add Files…", systemImage: "plus")
                    }
                    .keyboardShortcut("o")
                    .help("Choose photos (⌘O)")
                }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { model.add(urls) }
            }
    }

    @ViewBuilder
    private var content: some View {
        if model.jobs.isEmpty {
            ContentUnavailableView {
                Label("Drop Photos to Cut Out Their Subject", systemImage: "person.and.background.dotted")
            } description: {
                Text("Sammy finds the people, pets, or things in front and saves just them as a PNG with a transparent background, like Copy Subject in Photos. It all happens on this Mac.")
            } actions: {
                Button("Choose Files…") { choosing = true }
            }
            .dropHighlight(isTargeted)
        } else {
            List {
                ForEach(model.jobs) { job in
                    CutOutRow(job: job) { model.remove(job) }
                }
            }
            .listStyle(.inset)
        }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: model.isWorking)
                    .glassEffectID("summary", in: glass)
                Spacer(minLength: Design.spacingS)
                if model.jobs.contains(where: \.isFinished) {
                    Button("Clear") { model.clearFinished() }
                        .buttonStyle(.glass)
                        .glassEffectID("clear", in: glass)
                }
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    private var summary: String {
        if model.isWorking { return String(localized: "Cutting out…") }
        if model.jobs.isEmpty { return String(localized: "Copies go beside the originals") }
        let done = model.doneCount == 1 ? String(localized: "1 subject cut out") : String(localized: "\(model.doneCount) subjects cut out")
        return model.failedCount == 0 ? done : done + " · " + String(localized: "\(model.failedCount) failed")
    }
}

/// One photo: its name, what happened, and a way to find the cutout.
struct CutOutRow: View {
    let job: CutOutJob
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: Design.spacingS) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: output?.path ?? job.source.path))
                .resizable()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text((output ?? job.source).lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(isFailed ? .red : .secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: Design.spacingXS)
            switch job.state {
            case .waiting, .working:
                ProgressView()
                    .controlSize(.small)
            case .done(let output):
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([output])
                } label: {
                    Label("Show in Finder", systemImage: "magnifyingglass")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Show \(output.lastPathComponent) in Finder")
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
            }
        }
        .help(job.source.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
        .contextMenu {
            Button("Show Original in Finder") { NSWorkspace.shared.activateFileViewerSelecting([job.source]) }
            if let output {
                Button("Open \(output.lastPathComponent)") { NSWorkspace.shared.open(output) }
            }
            if job.isFinished {
                Button("Remove from List", action: onRemove)
            }
        }
    }

    private var output: URL? {
        if case .done(let url) = job.state { url } else { nil }
    }

    private var isFailed: Bool {
        if case .failed = job.state { true } else { false }
    }

    private var caption: String {
        switch job.state {
        case .waiting: String(localized: "Waiting…")
        case .working: String(localized: "Cutting out…")
        case .done(let output): [String(localized: "Transparent background"), OutputFolder.note(for: output, source: job.source)].compactMap(\.self).joined(separator: " · ")
        case .failed(let reason): reason
        }
    }
}
