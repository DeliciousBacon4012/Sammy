import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Compress: drop videos, pick options on the side, and Compress. Each gets a smaller copy
/// beside it; the originals stay as they are.
struct CompressView: View {
    @Bindable var model: CompressModel
    @AppStorage("compress.showsOptions") private var showsOptions = true
    @State private var importing = false
    @State private var isTargeted = false
    @Namespace private var glass

    var body: some View {
        content
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if !model.jobs.isEmpty { bar }
            }
            .dropDestination(for: URL.self) { urls, _ in
                model.add(urls) > 0
            } isTargeted: { isTargeted = $0 }
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: Design.radiusM)
                        .strokeBorder(.tint, lineWidth: 3)
                        .padding(Design.spacingS)
                        .allowsHitTesting(false)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.movie], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { model.add(urls) }
            }
            .inspector(isPresented: $showsOptions) {
                CompressOptions(settings: $model.settings)
                    .inspectorColumnWidth(min: 300, ideal: 310, max: 360)
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        importing = true
                    } label: {
                        Label("Add Videos…", systemImage: "plus")
                    }
                    .keyboardShortcut("o")
                    .help("Add videos to compress (⌘O)")
                    Button {
                        showsOptions.toggle()
                    } label: {
                        Label("Options", systemImage: "sidebar.trailing")
                    }
                    .help(showsOptions ? "Hide the options" : "Show the options")
                }
            }
            .navigationSubtitle(subtitle)
    }

    @ViewBuilder
    private var content: some View {
        if model.jobs.isEmpty {
            ContentUnavailableView {
                Label("Drop Videos Here", systemImage: "film.stack")
            } description: {
                Text("Sammy makes a smaller copy beside each one on your Mac's own video encoder. The originals stay as they are.")
            } actions: {
                Button("Add Videos…") { importing = true }
            }
        } else {
            List {
                ForEach(model.jobs) { job in
                    JobRow(model: model, job: job)
                }
            }
            .animation(.response, value: model.jobs.map(\.id))
        }
    }

    private var subtitle: String {
        model.jobs.count == 1 ? String(localized: "1 video") : String(localized: "\(model.jobs.count) videos")
    }

    /// Floats over the list on Liquid Glass, like Billy's status bar. Each action grows out of
    /// the others as it becomes useful and flows back when it isn't.
    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: model.isCompressing)
                    .glassEffectID("summary", in: glass)
                Spacer(minLength: Design.spacingS)
                if model.hasFinished, !model.isCompressing {
                    Button("Clear Finished") { model.clearFinished() }
                        .buttonStyle(.glass)
                        .glassEffectID("clear", in: glass)
                }
                if model.isCompressing {
                    Button("Stop All") { model.cancelAll() }
                        .buttonStyle(.glass)
                        .glassEffectID("stop", in: glass)
                }
                if model.readyCount > 0 {
                    Button(model.readyCount > 1 ? "Compress \(model.readyCount) Videos" : "Compress") { model.compressAll() }
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                        .glassEffectID("compress", in: glass)
                }
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
        .animation(.response, value: model.readyCount > 0)
        .animation(.response, value: model.isCompressing)
        .animation(.response, value: model.hasFinished)
    }

    private var summary: String {
        let compressing = model.jobs.count { $0.state.isCompressing || $0.state == .waiting }
        if compressing > 0 {
            return compressing == 1 ? String(localized: "Compressing 1 video…") : String(localized: "Compressing \(compressing) videos…")
        }
        let saved = model.saved
        if saved.before > 0 {
            let amount = (saved.before - saved.after).formatted(.byteCount(style: .file))
            return String(localized: "Saved \(amount) (\(Self.percent(before: saved.before, after: saved.after)))")
        }
        let total = model.jobs.reduce(Int64(0)) { $0 + $1.before }.formatted(.byteCount(style: .file))
        return String(localized: "\(subtitle) · \(total)")
    }

    /// "−85%".
    static func percent(before: Int64, after: Int64) -> String {
        guard before > 0 else { return "" }
        return "−" + (Double(before - after) / Double(before)).formatted(.percent.precision(.fractionLength(0)))
    }
}

/// One video: its picture, what it is, and how it's going.
private struct JobRow: View {
    let model: CompressModel
    let job: CompressJob

    var body: some View {
        HStack(spacing: Design.spacingM) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                Text(job.source.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: Design.spacingM)
            status
                .fixedSize()
        }
        .padding(.vertical, Design.spacingXS)
        .contextMenu {
            Button("Show Original in Finder") { NSWorkspace.shared.activateFileViewerSelecting([job.source]) }
            if case .done(let output, _) = job.state {
                Button("Show Compressed in Finder") { NSWorkspace.shared.activateFileViewerSelecting([output]) }
            }
            Divider()
            Button("Remove from List") { model.remove(job.id) }
        }
    }

    private var thumbnail: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image = job.details?.thumbnail {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "film")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 64, height: 40)
        .clipShape(.rect(cornerRadius: 8))
    }

    private var details: String {
        var parts: [String] = []
        if let details = job.details {
            parts.append("\(Int(details.size.width)) × \(Int(details.size.height))")
            parts.append(Duration.seconds(details.duration).formatted(.time(pattern: details.duration >= 3600 ? .hourMinuteSecond : .minuteSecond)))
        }
        parts.append(job.before.formatted(.byteCount(style: .file)))
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var status: some View {
        switch job.state {
        case .ready:
            if let estimate = model.estimate(for: job) {
                Text("About \(estimate.formatted(.byteCount(style: .file)))")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .help("What these options should make it, roughly")
            } else {
                Text("Ready").foregroundStyle(.secondary)
            }
        case .waiting:
            HStack(spacing: Design.spacingS) {
                Text("Waiting").foregroundStyle(.secondary)
                stopButton
            }
        case .compressing(let progress):
            HStack(spacing: Design.spacingS) {
                ProgressView(value: progress)
                    .frame(width: 120)
                Text(progress.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)
                stopButton
            }
        case .done(let output, let after):
            HStack(spacing: Design.spacingS) {
                // The size before is in the line under the name.
                Text(after.formatted(.byteCount(style: .file)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Badge(title: CompressView.percent(before: job.before, after: after), color: .green)
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([output])
                } label: {
                    Image(systemName: "magnifyingglass.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Show the smaller copy in Finder")
                .accessibilityLabel("Show in Finder")
            }
        case .alreadySmall:
            Badge(title: String(localized: "Already Small"), color: .secondary)
                .help("The compressed copy came out no smaller, so Sammy kept only the original.")
        case .failed(let message):
            HStack(spacing: Design.spacingS) {
                Badge(title: String(localized: "Couldn't Compress"), color: .orange)
                    .help(message)
                Button("Try Again") { model.retry(job.id) }
            }
        case .canceled:
            HStack(spacing: Design.spacingS) {
                Text("Stopped").foregroundStyle(.secondary)
                Button("Try Again") { model.retry(job.id) }
            }
        }
    }

    private var stopButton: some View {
        Button {
            model.cancel(job.id)
        } label: {
            Image(systemName: "xmark.circle.fill")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help("Stop")
        .accessibilityLabel("Stop")
    }
}

/// The choices for every video compressed next.
private struct CompressOptions: View {
    @Binding var settings: VideoSettings

    var body: some View {
        Form {
            Section {
                LabeledSegmentedPicker("Format", selection: $settings.codec, options: VideoSettings.Codec.allCases, name: \.title) { Text($0.title) }
                LabeledSegmentedPicker("Quality", selection: $settings.quality, options: VideoSettings.Quality.allCases, name: \.title, stacked: true) { Text($0.title) }
                Picker("Size", selection: $settings.maxShortSide) {
                    Text("Original").tag(Int?.none)
                    ForEach(VideoSettings.shortSides, id: \.self) { side in
                        Text(sizeTitle(side)).tag(Int?.some(side))
                    }
                }
                Picker("Frame Rate", selection: $settings.maxFrameRate) {
                    Text("Original").tag(Int?.none)
                    ForEach(VideoSettings.frameRates, id: \.self) { rate in
                        Text("\(rate) fps").tag(Int?.some(rate))
                    }
                }
            } header: {
                Text("Video")
            } footer: {
                Text(settings.codec == .hevc
                    ? "HEVC makes the smallest files, and keeps HDR. It plays on Apple devices and most others made since 2017."
                    : "H.264 plays everywhere, in files about half again as big. HDR becomes standard range.")
                    .foregroundStyle(.secondary)
            }
            Section("Audio") {
                Toggle("Include Audio", isOn: Binding(get: { !settings.removesAudio }, set: { settings.removesAudio = !$0 }))
            }
            Section {
                LabeledSegmentedPicker("File Type", selection: $settings.container, options: VideoSettings.Container.allCases, name: \.title) { Text($0.title) }
            } header: {
                Text("File")
            } footer: {
                Text("Saved beside the original as “Name (Compressed).\(settings.container.pathExtension)”. Sizes and frame rates are never raised.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func sizeTitle(_ side: Int) -> String {
        side == 2160 ? "4K" : "\(side)p"
    }
}
