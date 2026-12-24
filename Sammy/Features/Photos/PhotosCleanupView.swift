import AppKit
import SwiftUI

/// Clean Up › Photos: the biggest videos, screenshots, exact duplicates, and similar photos in
/// the Photos library as a grid, to select some and move them to Recently Deleted.
struct PhotosCleanupView: View {
    @Bindable var model: PhotosCleanupModel
    @Namespace private var glass

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.access == .allowed, model.items != nil || model.isReading { bar }
            }
            .animation(.response, value: model.isReading)
            .toolbar {
                if model.access == .allowed {
                    ToolbarItem(placement: .principal) { tabs }
                }
            }
            .task { if model.items == nil { model.read() } }
            .onChange(of: model.tab) { model.compareIfNeeded() }
            .confirmationDialog(deleteTitle, isPresented: $model.isConfirmingDelete) {
                Button("Delete", role: .destructive) { model.deleteSelected() }
            } message: {
                Text("They move to Recently Deleted in Photos for 30 days. With iCloud Photos on, they're removed from iCloud and your other devices too, which frees iCloud space.")
            }
            .alert("Couldn't Delete", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
    }

    private var tabs: some View {
        Picker("Show", selection: $model.tab) {
            Text("Big Videos").tag(PhotosCleanupModel.Tab.videos)
            Text("Screenshots").tag(PhotosCleanupModel.Tab.screenshots)
            Text("Duplicates").tag(PhotosCleanupModel.Tab.duplicates)
            Text("Similar").tag(PhotosCleanupModel.Tab.similar)
        }
        .pickerStyle(.segmented)
        .disabled(model.items == nil)
    }

    @ViewBuilder
    private var content: some View {
        switch model.access {
        case .notAsked:
            ContentUnavailableView {
                Label("Clean Up Photos", systemImage: "photo.on.rectangle.angled")
            } description: {
                Text("Find big videos, screenshots, duplicates, and photos that look alike in your Photos library. Sammy reads each item's kind, size, and date, and shows thumbnails. Nothing leaves this Mac, and nothing is deleted unless you choose it.")
            } actions: {
                Button("Allow Access to Photos…") { model.requestAccess() }
                    .buttonStyle(.glassProminent)
            }
        case .denied:
            ContentUnavailableView {
                Label("Sammy Can't See Photos", systemImage: "lock")
            } description: {
                Text("Access to Photos is off for Sammy. Turn it on in System Settings to find big videos, screenshots, and duplicates.")
            } actions: {
                Button("Open Privacy & Security") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") { NSWorkspace.shared.open(url) }
                }
                Button("Check Again") { model.read() }
            }
        case .allowed:
            if model.items == nil {
                ProgressView("Reading Photos…")
            } else {
                grid
            }
        }
    }

    @ViewBuilder
    private var grid: some View {
        if [.duplicates, .similar].contains(model.tab), model.sets == nil {
            ProgressView("Comparing Photos…")
        } else if model.shown.isEmpty {
            ContentUnavailableView(emptyTitle, systemImage: emptySymbol, description: Text(emptyDescription))
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 200), spacing: Design.spacingS)], alignment: .leading, spacing: Design.spacingS) {
                    if let sets = model.sets {
                        ForEach(sets, id: \.first!.id) { group in
                            Section {
                                cells(group)
                            } header: {
                                Text(setTitle(group))
                                    .font(.headline)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, Design.spacingM)
                            }
                        }
                    } else {
                        cells(model.shown)
                    }
                }
                .padding(Design.spacingL)
            }
        }
    }

    private func cells(_ items: [PhotoItem]) -> some View {
        ForEach(items) { item in
            Button { model.toggle(item) } label: {
                PhotoCell(item: item, isSelected: model.selection.contains(item.id), model: model)
            }
            .buttonStyle(.plain)
        }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: model.isReading || model.isComparing || model.isDeleting)
                    .glassEffectID("summary", in: glass)
                Spacer(minLength: Design.spacingS)
                if model.selection.isEmpty {
                    Button(selectTitle) { model.selectAll() }
                        .buttonStyle(.glass)
                        .disabled(model.shown.isEmpty)
                        .glassEffectID("select", in: glass)
                } else {
                    Button("Deselect All") { model.selection = [] }
                        .buttonStyle(.glass)
                        .glassEffectID("select", in: glass)
                    Button("Delete…", role: .destructive) { model.isConfirmingDelete = true }
                        .buttonStyle(.glass)
                        .disabled(model.isDeleting)
                        .glassEffectID("delete", in: glass)
                }
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
        .animation(.response, value: model.selection.isEmpty)
    }

    private var summary: String {
        if model.isReading { return String(localized: "Reading Photos…") }
        if model.isDeleting { return String(localized: "Deleting…") }
        if !model.selection.isEmpty {
            let count = model.selection.count == 1 ? String(localized: "1 selected") : String(localized: "\(model.selection.count) selected")
            return count + " · " + model.selectedSize.formatted(.byteCount(style: .file))
        }
        switch model.tab {
        case .videos:
            return model.bigVideos.count == 1 ? String(localized: "1 video") : String(localized: "\(model.bigVideos.count) biggest videos")
        case .screenshots:
            let shots = model.screenshots
            let size = shots.reduce(0) { $0 + ($1.size ?? 0) }.formatted(.byteCount(style: .file))
            return shots.count == 1 ? String(localized: "1 screenshot · \(size)") : String(localized: "\(shots.count) screenshots · \(size)")
        case .duplicates, .similar:
            guard let groups = model.sets else { return String(localized: "Comparing photos…") }
            if groups.isEmpty { return model.tab == .similar ? String(localized: "No similar photos") : String(localized: "No duplicates") }
            let extra = groups.reduce(0) { $0 + PhotoDuplicates.extra($1) }.formatted(.byteCount(style: .file))
            return groups.count == 1 ? String(localized: "1 set · \(extra) extra") : String(localized: "\(groups.count) sets · \(extra) extra")
        }
    }

    /// "3 copies · 8 MB extra", or for photos that look alike, "3 alike · 8 MB extra".
    private func setTitle(_ group: [PhotoItem]) -> String {
        let extra = PhotoDuplicates.extra(group).formatted(.byteCount(style: .file))
        return model.tab == .similar ? String(localized: "\(group.count) alike · \(extra) extra") : String(localized: "\(group.count) copies · \(extra) extra")
    }

    private var selectTitle: LocalizedStringKey {
        switch model.tab {
        case .duplicates: "Select Extra Copies"
        case .similar: "Select All but the Largest"
        case .videos, .screenshots: "Select All"
        }
    }

    private var deleteTitle: String {
        model.selection.count == 1 ? String(localized: "Delete 1 item from Photos?") : String(localized: "Delete \(model.selection.count) items from Photos?")
    }

    private var emptyTitle: LocalizedStringKey {
        switch model.tab {
        case .videos: "No Videos"
        case .screenshots: "No Screenshots"
        case .duplicates: "No Duplicates"
        case .similar: "No Similar Photos"
        }
    }

    private var emptyDescription: LocalizedStringKey {
        switch model.tab {
        case .videos: "There are no videos in your Photos library."
        case .screenshots: "There are no screenshots in your Photos library."
        case .duplicates: "No two photos or videos are exactly the same. Only originals on this Mac are compared, so nothing is downloaded from iCloud."
        case .similar: "No photos taken within a few minutes of each other look alike. Sammy compares the small copies Photos keeps on this Mac, so nothing is downloaded from iCloud."
        }
    }

    private var emptySymbol: String {
        switch model.tab {
        case .videos: "video"
        case .screenshots: "camera.viewfinder"
        case .duplicates: "square.on.square"
        case .similar: "photo.stack"
        }
    }
}

/// One thumbnail, with its size (and length, for videos) and a check mark when selected.
private struct PhotoCell: View {
    let item: PhotoItem
    let isSelected: Bool
    let model: PhotosCleanupModel
    @State private var image: NSImage?

    var body: some View {
        Color.secondary.opacity(0.12)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipShape(.rect(cornerRadius: Design.radiusS))
            .overlay(alignment: .bottomLeading) {
                Text(caption)
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .glassEffect(.regular, in: .capsule)
                    .padding(6)
            }
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .tint)
                        .padding(6)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: Design.radiusS)
                    .strokeBorder(.tint, lineWidth: isSelected ? 3 : 0)
            }
            .contentShape(.rect)
            .task(id: item.id) { image = await model.thumbnail(item.id, side: 200) }
            .help(item.created.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var caption: String {
        let size = item.size.map { $0.formatted(.byteCount(style: .file)) }
        guard item.kind == .video, item.duration > 0 else { return size ?? "" }
        let length = Duration.seconds(item.duration).formatted(.time(pattern: item.duration >= 3600 ? .hourMinuteSecond : .minuteSecond))
        return [length, size].compactMap { $0 }.joined(separator: " · ")
    }

    private var accessibilityText: String {
        let kind = switch item.kind {
        case .video: String(localized: "Video")
        case .screenshot: String(localized: "Screenshot")
        case .photo: String(localized: "Photo")
        }
        return [kind, caption, item.created?.formatted(date: .abbreviated, time: .omitted)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
