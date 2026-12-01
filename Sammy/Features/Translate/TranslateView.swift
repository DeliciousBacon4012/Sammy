import AppKit
import SwiftUI
import Translation
import UniformTypeIdentifiers

/// Files › Translate: drop subtitles or text files; each gets a translated copy beside it.
struct TranslateView: View {
    @Bindable var model: TranslateModel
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
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        choosing = true
                    } label: {
                        Label("Add Files…", systemImage: "plus")
                    }
                    .keyboardShortcut("o")
                    .help("Choose subtitles, text files, or pictures (⌘O)")
                }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [UTType(filenameExtension: "srt") ?? .plainText, .plainText, .image], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { model.add(urls) }
            }
            .task { model.loadLanguages() }
    }

    @ViewBuilder
    private var content: some View {
        if model.jobs.isEmpty {
            ContentUnavailableView {
                Label("Drop Subtitles, Text, or Pictures to Translate", systemImage: "translate")
            } description: {
                Text("Subtitles (.srt), text files, and pictures of signs, menus, or screenshots. Sammy saves a translated copy beside each one, like “Talk.fr.srt”. Reading and translating happen on this Mac; nothing is sent anywhere.")
            } actions: {
                Button("Choose Files…") { choosing = true }
            }
            .dropHighlight(isTargeted)
        } else {
            List {
                ForEach(model.jobs) { job in
                    TranslateRow(job: job) { model.remove(job) }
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
                Picker("From", selection: $model.source) {
                    Text("Detect Language").tag("")
                    Divider()
                    ForEach(model.languages, id: \.self) { Text(TranslationLanguages.name(of: $0)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("The language the files are in")
                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Picker("To", selection: $model.target) {
                    ForEach(model.languages, id: \.self) { Text(TranslationLanguages.name(of: $0)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(model.languages.isEmpty)
                .help("The language to translate into")
                if model.isWorking {
                    Button("Stop") { model.stop() }
                        .buttonStyle(.glass)
                        .keyboardShortcut(".", modifiers: .command)
                        .help("Translate no more files after this one (⌘.)")
                        .glassEffectID("stop", in: glass)
                }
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
        if model.isWorking { return String(localized: "Translating…") }
        if model.jobs.isEmpty { return String(localized: "Saved beside the originals") }
        let done = model.doneCount == 1 ? String(localized: "1 file translated") : String(localized: "\(model.doneCount) files translated")
        return model.failedCount == 0 ? done : done + " · " + String(localized: "\(model.failedCount) failed")
    }

    private var subtitle: String {
        model.jobs.isEmpty ? String(localized: "Subtitles, text, and pictures") : (model.jobs.count == 1 ? String(localized: "1 file") : String(localized: "\(model.jobs.count) files"))
    }
}

/// One file: its icon and name, what happened, and a way to find the translation.
struct TranslateRow: View {
    let job: TranslateJob
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: Design.spacingS) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: iconPath))
                .resizable()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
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
            case .done(let output, _):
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
            if case .done(let output, _) = job.state {
                Button("Open \(output.lastPathComponent)") { NSWorkspace.shared.open(output) }
            }
            if job.isFinished {
                Button("Remove from List", action: onRemove)
            }
        }
    }

    private var isFailed: Bool {
        if case .failed = job.state { true } else { false }
    }

    private var name: String {
        if case .done(let output, _) = job.state { return output.lastPathComponent }
        return job.source.lastPathComponent
    }

    private var iconPath: String {
        if case .done(let output, _) = job.state { return output.path }
        return job.source.path
    }

    private var caption: String {
        switch job.state {
        case .waiting: String(localized: "Waiting…")
        case .working: String(localized: "Translating…")
        case .done(let output, let count):
            output.pathExtension == "srt"
                ? (count == 1 ? String(localized: "1 subtitle translated") : String(localized: "\(count) subtitles translated"))
                : (count == 1 ? String(localized: "1 line translated") : String(localized: "\(count) lines translated"))
        case .failed(let reason): reason
        }
    }
}
