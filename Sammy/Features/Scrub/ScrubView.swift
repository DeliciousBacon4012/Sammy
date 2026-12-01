import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Files › Remove Details: drop pictures, videos, and PDFs; each gets a clean copy at once.
/// The same screen is Files › Blur Details for a model in `.blur` mode.
struct ScrubView: View {
    @Bindable var model: ScrubModel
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
                    .help("Choose pictures, videos, or PDFs (⌘O)")
                }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: isBlur ? [.image, .movie] : [.image, .movie, .pdf], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { model.add(urls) }
            }
    }

    @ViewBuilder
    private var content: some View {
        if model.jobs.isEmpty {
            ContentUnavailableView {
                if isBlur {
                    Label("Drop Files to Blur Faces and Details", systemImage: "person.crop.square")
                } else {
                    Label("Drop Files to Remove Their Details", systemImage: "eye.slash")
                }
            } description: {
                Text(isBlur
                    ? "Pictures, screenshots, and videos. Sammy saves a copy with faces pixelated and email addresses, phone numbers, and street addresses covered. It reads the text on this Mac; nothing is sent anywhere."
                    : "Pictures, videos, and PDFs. Sammy saves a copy without where, on what, and by whom it was made: location, camera and phone, serial numbers, software, and author. What the file shows stays the same.")
            } actions: {
                Button("Choose Files…") { choosing = true }
            }
            .background(isTargeted ? Color.accentColor.opacity(0.08) : .clear)
        } else {
            List {
                ForEach(model.jobs) { job in
                    ScrubRow(job: job, isBlur: isBlur) { model.remove(job) }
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
                Toggle("Replace Originals", isOn: $model.replacesOriginals)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Move each original to the Trash and give the clean copy its name")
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
        if model.isWorking { return isBlur ? String(localized: "Blurring…") : String(localized: "Removing details…") }
        if model.jobs.isEmpty {
            return model.replacesOriginals
                ? String(localized: "Originals go to the Trash")
                : String(localized: "Copies go beside the originals")
        }
        let done = if isBlur {
            model.doneCount == 1 ? String(localized: "1 file blurred") : String(localized: "\(model.doneCount) files blurred")
        } else {
            model.doneCount == 1 ? String(localized: "1 file cleaned") : String(localized: "\(model.doneCount) files cleaned")
        }
        return model.failedCount == 0 ? done : done + " · " + String(localized: "\(model.failedCount) failed")
    }

    private var isBlur: Bool { model.mode == .blur }

    private var subtitle: String {
        model.jobs.isEmpty ? (isBlur ? String(localized: "Pictures and videos") : String(localized: "Pictures, videos, and PDFs")) : (model.jobs.count == 1 ? String(localized: "1 file") : String(localized: "\(model.jobs.count) files"))
    }
}

/// One file: its icon and name, what happened, and a way to find the clean copy.
struct ScrubRow: View {
    let job: ScrubJob
    var isBlur = false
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
            case .done(let output):
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([output])
                } label: {
                    Label("Show in Finder", systemImage: "magnifyingglass")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Show the clean copy in Finder")
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
            }
        }
        .help(job.source.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
        .contextMenu {
            Button("Show Original in Finder") { NSWorkspace.shared.activateFileViewerSelecting([job.source]) }
            if job.isFinished {
                Button("Remove from List", action: onRemove)
            }
        }
    }

    /// How many were covered in a picture; a video only says it's done.
    private var blurNote: String {
        switch job.covered {
        case nil: String(localized: "Faces and private text covered")
        case 0: String(localized: "Nothing private found")
        case 1: String(localized: "1 face or detail covered")
        case let count?: String(localized: "\(count) faces and details covered")
        }
    }

    private var isFailed: Bool {
        if case .failed = job.state { true } else { false }
    }

    /// The clean copy once there is one, so the name shown is the one to look for.
    private var name: String {
        if case .done(let output) = job.state { return output.lastPathComponent }
        return job.source.lastPathComponent
    }

    private var iconPath: String {
        if case .done(let output) = job.state { return output.path }
        return job.source.path
    }

    private var caption: String {
        switch job.state {
        case .waiting: String(localized: "Waiting…")
        case .working: isBlur ? String(localized: "Blurring…") : String(localized: "Removing details…")
        case .done(let output):
            [isBlur ? blurNote : String(localized: "Location, device, and author removed"),
             output.deletingPathExtension().lastPathComponent == job.source.deletingPathExtension().lastPathComponent ? String(localized: "Original in the Trash") : nil]
                .compactMap(\.self).joined(separator: " · ")
        case .failed(let reason): reason
        }
    }
}
