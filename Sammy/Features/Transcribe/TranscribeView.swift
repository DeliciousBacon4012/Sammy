import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Files › Transcribe: drop recordings and videos; each gets subtitles or a text file beside it.
struct TranscribeView: View {
    @Bindable var model: TranscribeModel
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
                    .help("Choose recordings or videos (⌘O)")
                }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio, .movie], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { model.add(urls) }
            }
            .task { model.loadLanguages() }
    }

    @ViewBuilder
    private var content: some View {
        if model.jobs.isEmpty {
            ContentUnavailableView {
                Label("Drop Recordings or Videos to Transcribe", systemImage: "captions.bubble")
            } description: {
                Text("Sammy writes subtitles or a text file beside each one. Apple's speech model listens on this Mac; nothing is sent anywhere.")
            } actions: {
                Button("Choose Files…") { choosing = true }
            }
            .dropHighlight(isTargeted)
        } else {
            List {
                ForEach(model.jobs) { job in
                    TranscribeRow(job: job, waitingFor: model.isLanguageInstalled ? nil : TranscribeModel.name(of: model.language)) { model.remove(job) }
                }
            }
            .listStyle(.inset)
        }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: model.isWorking || model.isInstalling)
                    .glassEffectID("summary", in: glass)
                    .help(model.installError ?? "")
                Spacer(minLength: Design.spacingS)
                if model.hasLoadedLanguages, !model.language.isEmpty, !model.isLanguageInstalled, !model.isInstalling {
                    Button("Download") { model.installLanguage() }
                        .buttonStyle(.glassProminent)
                        .glassEffectID("download", in: glass)
                        .help("Download \(TranscribeModel.name(of: model.language)) from Apple. macOS keeps it for every app that transcribes.")
                }
                Picker("Language", selection: $model.language) {
                    if !onThisMac.isEmpty {
                        Section("On This Mac") {
                            ForEach(onThisMac, id: \.self) { Text(TranscribeModel.name(of: $0)).tag($0) }
                        }
                    }
                    if !toDownload.isEmpty {
                        Section("Download from Apple") {
                            ForEach(toDownload, id: \.self) { Text(TranscribeModel.name(of: $0)).tag($0) }
                        }
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(model.supported.isEmpty)
                .help("The language spoken in the files")
                Picker("Save As", selection: $model.format) {
                    Text("Subtitles").tag(TranscriptFormat.subtitles)
                    Text("Text").tag(TranscriptFormat.text)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Subtitles (.srt), which video players show with the video, or plain text (.txt)")
                if model.isWorking {
                    Button("Stop") { model.stop() }
                        .buttonStyle(.glass)
                        .keyboardShortcut(".", modifiers: .command)
                        .help("Stop transcribing (⌘.)")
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

    private var onThisMac: [String] { model.supported.filter { model.installed.contains($0) } }
    private var toDownload: [String] { model.supported.filter { !model.installed.contains($0) } }

    private var summary: String {
        if model.isInstalling { return String(localized: "Downloading the speech model…") }
        if model.installError != nil { return String(localized: "Couldn't download the speech model") }
        if model.hasLoadedLanguages, model.supported.isEmpty { return String(localized: "This Mac can't transcribe") }
        if model.hasLoadedLanguages, !model.language.isEmpty, !model.isLanguageInstalled {
            return String(localized: "Needs a one-time download")
        }
        if model.isWorking { return String(localized: "Listening…") }
        if model.jobs.isEmpty { return String(localized: "Saved beside the originals") }
        let done = model.doneCount == 1 ? String(localized: "1 file transcribed") : String(localized: "\(model.doneCount) files transcribed")
        return model.failedCount == 0 ? done : done + " · " + String(localized: "\(model.failedCount) failed")
    }

    private var subtitle: String {
        model.jobs.isEmpty ? String(localized: "Recordings and videos") : (model.jobs.count == 1 ? String(localized: "1 file") : String(localized: "\(model.jobs.count) files"))
    }
}

/// One file: its icon and name, how far along it is, and a way to find what was written.
struct TranscribeRow: View {
    let job: TranscribeJob
    /// The language files are waiting for, when it isn't on this Mac yet.
    var waitingFor: String?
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
            case .waiting where waitingFor != nil:
                Image(systemName: "clock")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            case .waiting:
                ProgressView()
                    .controlSize(.small)
            case .working(let fraction):
                ProgressView(value: fraction)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .accessibilityLabel("Listening")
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

    /// What was written once it's there, so the name shown is the one to look for.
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
        case .waiting: waitingFor.map { String(localized: "Waiting for \($0)…") } ?? String(localized: "Waiting…")
        case .working(let fraction): fraction > 0 ? String(localized: "Listening… \(Int(fraction * 100))%") : String(localized: "Listening…")
        case .done(let output, let count):
            output.pathExtension == TranscriptFormat.subtitles.rawValue
                ? (count == 1 ? String(localized: "1 subtitle") : String(localized: "\(count) subtitles"))
                : (count == 1 ? String(localized: "1 line") : String(localized: "\(count) lines"))
        case .failed(let reason): reason
        }
    }
}
