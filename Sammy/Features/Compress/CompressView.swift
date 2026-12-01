import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Compress: drop videos, images, PDFs, and GIFs, pick options on the side, and Compress. Each
/// gets a smaller copy (or a GIF, or a video) beside it, or in its place with Replace Originals.
struct CompressView: View {
    @Bindable var model: CompressModel
    @AppStorage("compress.showsOptions") private var showsOptions = true
    @AppStorage("compress.optionsTab") private var optionsTab = OptionsTab.video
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
            .fileImporter(isPresented: $importing, allowedContentTypes: [.movie, .image, .pdf], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { model.add(urls) }
            }
            .inspector(isPresented: $showsOptions) {
                CompressOptions(video: $model.videoSettings, image: $model.imageSettings, pdf: $model.pdfSettings, gif: $model.gifSettings, replacesOriginals: $model.replacesOriginals, tab: $optionsTab)
                    .inspectorColumnWidth(min: 300, ideal: 310, max: 360)
            }
            // The options follow what's at the top of the list.
            .onChange(of: model.jobs.first?.kind) { _, kind in
                if let kind { optionsTab = OptionsTab(kind) }
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        importing = true
                    } label: {
                        Label("Add Files…", systemImage: "plus")
                    }
                    .keyboardShortcut("o")
                    .help("Add videos, images, or PDFs to compress (⌘O)")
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
                Label("Drop Videos, Images, and PDFs Here", systemImage: "tray.and.arrow.down")
            } description: {
                Text("Sammy makes a smaller copy beside each one with your Mac's own encoders. The originals stay as they are.")
            } actions: {
                Button("Add Files…") { importing = true }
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
        Self.count(model.jobs)
    }

    /// "2 videos", "1 PDF", or "2 videos, 1 image, and 3 PDFs".
    static func count(_ jobs: [CompressJob]) -> String {
        let videos = jobs.count { $0.kind == .video }
        let images = jobs.count { $0.kind == .image }
        let pdfs = jobs.count { $0.kind == .pdf }
        let gifs = jobs.count { $0.kind == .gif }
        var parts: [String] = []
        if videos > 0 { parts.append(videos == 1 ? String(localized: "1 video") : String(localized: "\(videos) videos")) }
        if images > 0 { parts.append(images == 1 ? String(localized: "1 image") : String(localized: "\(images) images")) }
        if pdfs > 0 { parts.append(pdfs == 1 ? String(localized: "1 PDF") : String(localized: "\(pdfs) PDFs")) }
        if gifs > 0 { parts.append(gifs == 1 ? String(localized: "1 GIF") : String(localized: "\(gifs) GIFs")) }
        return parts.isEmpty ? String(localized: "No files") : parts.formatted(.list(type: .and))
    }

    /// "Compress", or "Compress 3 Videos", "3 Images", "3 PDFs", "3 GIFs", or "3 Files";
    /// "Convert" when every one becomes another kind of file.
    private var compressTitle: String {
        let ready = model.jobs.filter { $0.state == .ready }
        let converts = !ready.isEmpty && ready.allSatisfy(model.converts)
        guard ready.count > 1, let kind = ready.first?.kind else {
            return converts ? String(localized: "Convert") : String(localized: "Compress")
        }
        guard ready.allSatisfy({ $0.kind == kind }) else { return String(localized: "Compress \(ready.count) Files") }
        return switch (kind, converts) {
        case (.video, true): String(localized: "Convert \(ready.count) Videos")
        case (.gif, true): String(localized: "Convert \(ready.count) GIFs")
        case (.video, _): String(localized: "Compress \(ready.count) Videos")
        case (.image, _): String(localized: "Compress \(ready.count) Images")
        case (.pdf, _): String(localized: "Compress \(ready.count) PDFs")
        case (.gif, _): String(localized: "Compress \(ready.count) GIFs")
        }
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
                        .keyboardShortcut(".", modifiers: .command)
                        .help("Stop every file still compressing (⌘.)")
                        .glassEffectID("stop", in: glass)
                }
                if model.readyCount > 0 {
                    Button(compressTitle) { model.compressAll() }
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
        let compressing = model.jobs.filter { $0.state.isCompressing || $0.state == .waiting }
        if !compressing.isEmpty {
            return String(localized: "Compressing \(Self.count(compressing))…")
        }
        let saved = model.saved
        if saved.before > saved.after {
            let amount = (saved.before - saved.after).formatted(.byteCount(style: .file))
            return String(localized: "Saved \(amount) (\(Self.percent(before: saved.before, after: saved.after)))")
        }
        let finished = model.jobs.filter { if case .done = $0.state { true } else { false } }
        if !finished.isEmpty {
            return String(localized: "Finished \(Self.count(finished))")
        }
        let total = model.jobs.reduce(Int64(0)) { $0 + $1.before }.formatted(.byteCount(style: .file))
        return String(localized: "\(subtitle) · \(total)")
    }

    /// "−85%".
    /// "−85%", or "+120%" for a GIF bigger than its video. Never "−100%" while anything is left.
    static func percent(before: Int64, after: Int64) -> String {
        guard before > 0 else { return "" }
        if after > before {
            return "+" + (Double(after - before) / Double(before)).formatted(.percent.precision(.fractionLength(0)))
        }
        var saved = Double(before - after) / Double(before)
        if after > 0 { saved = min(saved, 0.99) }
        return "−" + saved.formatted(.percent.precision(.fractionLength(0)))
    }
}

/// One video, image, or PDF: its picture, what it is, and how it's going.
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
                Text(failure ?? details)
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
                Image(systemName: Self.symbol(for: job.kind))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 64, height: 40)
        .clipShape(.rect(cornerRadius: 8))
    }

    private static func symbol(for kind: CompressJob.Kind) -> String {
        switch kind {
        case .video: "film"
        case .image: "photo"
        case .pdf: "doc.richtext"
        case .gif: "play.rectangle.on.rectangle"
        }
    }

    /// Why it couldn't be compressed, in place of its details.
    private var failure: String? {
        if case .failed(let message, _) = job.state { return message }
        return nil
    }

    private var details: String {
        var parts: [String] = []
        if let pages = job.details?.pages {
            parts.append(pages == 1 ? String(localized: "1 page") : String(localized: "\(pages) pages"))
        } else if let details = job.details {
            parts.append("\(Int(details.size.width)) × \(Int(details.size.height))")
            if let duration = details.duration {
                parts.append(Duration.seconds(duration).formatted(.time(pattern: duration >= 3600 ? .hourMinuteSecond : .minuteSecond)))
            }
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
        case .compressing where job.kind == .image || job.kind == .pdf:
            // Pictures and PDFs report no steps along the way.
            HStack(spacing: Design.spacingS) {
                ProgressView().controlSize(.small)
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
                Badge(title: CompressView.percent(before: job.before, after: after), color: after < job.before ? .green : .secondary)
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
        case .failed(_, let canRetry):
            HStack(spacing: Design.spacingS) {
                Badge(title: String(localized: "Couldn't Compress"), color: .orange)
                if canRetry {
                    Button("Try Again") { model.retry(job.id) }
                }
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

/// Which options the inspector shows.
enum OptionsTab: String {
    case video
    case image
    case pdf

    init(_ kind: CompressJob.Kind) {
        self = switch kind {
        case .video: .video
        case .image: .image
        case .pdf: .pdf
        case .gif: .video
        }
    }
}

/// The Videos tab's formats. GIF turns videos into GIFs; the others turn GIFs into videos.
private enum VideoFormat: String, CaseIterable, Identifiable {
    case hevc
    case h264
    case gif

    var id: String { rawValue }
    var title: String {
        switch self {
        case .hevc: "HEVC"
        case .h264: "H.264"
        case .gif: "GIF"
        }
    }
}

/// The choices for every file compressed next, each kind on its own tab.
private struct CompressOptions: View {
    @Binding var video: VideoSettings
    @Binding var image: ImageSettings
    @Binding var pdf: PDFSettings
    @Binding var gif: GIFSettings
    @Binding var replacesOriginals: Bool
    @Binding var tab: OptionsTab

    var body: some View {
        VStack(spacing: 0) {
            Picker("Options For", selection: $tab) {
                Text("Videos").tag(OptionsTab.video)
                Text("Images").tag(OptionsTab.image)
                Text("PDFs").tag(OptionsTab.pdf)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.top, Design.spacingM)
            switch tab {
            case .video: videoOptions
            case .image: imageOptions
            case .pdf: pdfOptions
            }
        }
        .animation(.response, value: tab)
    }

    /// HEVC, H.264, or GIF, across the video and GIF settings.
    private var format: Binding<VideoFormat> {
        Binding {
            gif.makesGIFs ? .gif : video.codec == .hevc ? .hevc : .h264
        } set: { format in
            gif.makesGIFs = format == .gif
            if format == .hevc { video.codec = .hevc }
            if format == .h264 { video.codec = .h264 }
        }
    }

    private var videoOptions: some View {
        Form {
            if gif.makesGIFs {
                gifOptions
            } else {
                videoFileOptions
            }
            originalOptions
        }
        .formStyle(.grouped)
        .animation(.response, value: gif.makesGIFs)
    }

    @ViewBuilder
    private var gifOptions: some View {
        Section {
            LabeledSegmentedPicker("Format", selection: format, options: VideoFormat.allCases, name: \.title) { Text($0.title) }
            Picker("Largest Side", selection: $gif.maxSide) {
                Text("Original").tag(Int?.none)
                ForEach(GIFSettings.sides, id: \.self) { side in
                    Text("\(side, format: .number.grouping(.never)) px").tag(Int?.some(side))
                }
            }
            Picker("Frame Rate", selection: $gif.frameRate) {
                ForEach(GIFSettings.frameRates, id: \.self) { rate in
                    Text("\(rate) fps").tag(rate)
                }
            }
        } header: {
            Text("Video")
        } footer: {
            Text("Videos become GIFs that loop, and GIFs get smaller. A GIF is often bigger than its video, so keep them short.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var videoFileOptions: some View {
            Section {
                LabeledSegmentedPicker("Format", selection: format, options: VideoFormat.allCases, name: \.title) { Text($0.title) }
                LabeledSegmentedPicker("Quality", selection: $video.quality, options: VideoSettings.Quality.allCases, name: \.title, stacked: true) { Text($0.title) }
                Picker("Size", selection: $video.maxShortSide) {
                    Text("Original").tag(Int?.none)
                    ForEach(VideoSettings.shortSides, id: \.self) { side in
                        Text(side == 2160 ? "4K" : "\(side)p").tag(Int?.some(side))
                    }
                }
                Picker("Frame Rate", selection: $video.maxFrameRate) {
                    Text("Original").tag(Int?.none)
                    ForEach(VideoSettings.frameRates, id: \.self) { rate in
                        Text("\(rate) fps").tag(Int?.some(rate))
                    }
                }
            } header: {
                Text("Video")
            } footer: {
                Text(video.codec == .hevc
                    ? "HEVC makes the smallest files, and keeps HDR. It plays on Apple devices and most others made since 2017. GIFs become HEVC videos too, usually far smaller."
                    : "H.264 plays everywhere, in files about half again as big. HDR becomes standard range. GIFs become H.264 videos too.")
                    .foregroundStyle(.secondary)
            }
            Section("Audio") {
                Toggle("Include Audio", isOn: Binding(get: { !video.removesAudio }, set: { video.removesAudio = !$0 }))
            }
            Section {
                LabeledSegmentedPicker("File Type", selection: $video.container, options: VideoSettings.Container.allCases, name: \.title) { Text($0.title) }
            } header: {
                Text("File")
            } footer: {
                Text("Sizes and frame rates are never raised.")
                    .foregroundStyle(.secondary)
            }
    }

    private var imageOptions: some View {
        Form {
            Section {
                Picker("Format", selection: $image.format) {
                    ForEach(ImageSettings.Format.allCases) { format in
                        Text(format.title).tag(format)
                    }
                }
                LabeledSegmentedPicker("Quality", selection: $image.quality, options: ImageSettings.Quality.allCases, name: \.title, stacked: true) { Text($0.title) }
                    .disabled(image.format == .png || image.format == .tiff)
                Picker("Largest Side", selection: $image.maxLongSide) {
                    Text("Original").tag(Int?.none)
                    ForEach(ImageSettings.longSides, id: \.self) { side in
                        Text("\(side, format: .number.grouping(.never)) px").tag(Int?.some(side))
                    }
                }
            } header: {
                Text("Image")
            } footer: {
                Text(formatNote)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Remove Location", isOn: $image.removesLocation)
                Toggle("Remove Camera Details", isOn: $image.removesCameraDetails)
            } header: {
                Text("Privacy")
            } footer: {
                Text("Camera details are the make, model, lens, and serial numbers. The date taken and the colors stay.")
                    .foregroundStyle(.secondary)
            }
            originalOptions
        }
        .formStyle(.grouped)
    }

    private var pdfOptions: some View {
        Form {
            Section {
                LabeledSegmentedPicker("Quality", selection: $pdf.quality, options: PDFSettings.Quality.allCases, name: \.title, stacked: true) { Text($0.title) }
            } header: {
                Text("PDF")
            } footer: {
                Text(pdfNote)
                    .foregroundStyle(.secondary)
            }
            originalOptions
        }
        .formStyle(.grouped)
    }

    private var pdfNote: String {
        let resolution = PDFMath.pictures(pdf.quality).resolution
        let use = switch pdf.quality {
        case .smaller: String(localized: "for reading on a screen")
        case .balanced: String(localized: "for screens and everyday printing")
        case .best: String(localized: "for printing")
        }
        return String(localized: "Pictures inside become JPEG at \(resolution) dpi, \(use). Text and drawings stay sharp and searchable. PDFs with a password stay as they are.")
    }

    private var formatNote: String {
        let note = switch image.format {
        case .original: String(localized: "Each image keeps its format. Ones macOS can't write, like WebP, become JPEG.")
        case .heic: String(localized: "HEIC makes the smallest files, and keeps HDR. It opens on Apple devices and most others made since 2017.")
        case .jpeg: String(localized: "JPEG opens everywhere. See-through parts turn white.")
        case .png: String(localized: "PNG is lossless, so only a smaller size makes it smaller.")
        case .tiff: String(localized: "TIFF is lossless, for printing and editing, so only a smaller size makes it smaller.")
        }
        return note + " " + String(localized: "Sizes are never raised.")
    }

    /// The same switch on every tab: where the copies go.
    private var originalOptions: some View {
        Section {
            Toggle("Replace Originals", isOn: $replacesOriginals)
        } header: {
            Text("Original")
        } footer: {
            Text(replacesOriginals
                ? "Each original goes to the Trash, and its copy takes its name. Files that come out no smaller stay as they are."
                : "Each copy is saved beside its original as “Name (Compressed)”.")
                .foregroundStyle(.secondary)
        }
    }
}
