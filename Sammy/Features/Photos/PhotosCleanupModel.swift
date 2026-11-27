import AppKit
import Foundation
import Observation

/// Clean Up › Photos: the library's biggest videos, its screenshots, and exact duplicates, to
/// pick some and move them to Recently Deleted. Nothing is read until access is allowed.
@Observable
final class PhotosCleanupModel {
    enum Tab: String, CaseIterable {
        case videos, screenshots, duplicates
    }

    var tab = Tab.videos
    private(set) var access: PhotoAccess
    private(set) var items: [PhotoItem]?
    private(set) var isReading = false
    private(set) var duplicates: [[PhotoItem]]?
    private(set) var isFindingDuplicates = false
    private(set) var isDeleting = false
    var selection: Set<String> = []
    /// The Delete… confirmation is showing.
    var isConfirmingDelete = false
    var errorMessage: String?

    @ObservationIgnored let library: any PhotoLibrary
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var duplicatesTask: Task<Void, Never>?
    @ObservationIgnored private var deleteTask: Task<Void, Never>?
    @ObservationIgnored private let thumbnails = NSCache<NSString, NSImage>()

    init(library: any PhotoLibrary) {
        self.library = library
        access = library.access
    }

    /// The 100 biggest videos.
    var bigVideos: [PhotoItem] {
        Array((items ?? []).filter { $0.kind == .video }.sorted { ($0.size ?? 0) > ($1.size ?? 0) }.prefix(100))
    }

    /// Newest first.
    var screenshots: [PhotoItem] {
        (items ?? []).filter { $0.kind == .screenshot }.sorted { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }
    }

    /// What's shown on the current tab.
    var shown: [PhotoItem] {
        switch tab {
        case .videos: bigVideos
        case .screenshots: screenshots
        case .duplicates: duplicates?.flatMap { $0 } ?? []
        }
    }

    var selectedSize: Int64 {
        (items ?? []).filter { selection.contains($0.id) }.reduce(0) { $0 + ($1.size ?? 0) }
    }

    func requestAccess() {
        Task {
            access = await library.requestAccess()
            if access == .allowed { read() }
        }
    }

    func read() {
        access = library.access
        guard access == .allowed, !isReading else { return }
        isReading = true
        duplicates = nil
        task = Task {
            items = await library.items()
            selection.formIntersection(Set(items?.map(\.id) ?? []))
            isReading = false
            if tab == .duplicates { findDuplicates() }
        }
    }

    func waitUntilRead() async {
        await task?.value
        await duplicatesTask?.value
        await deleteTask?.value
    }

    func findDuplicates() {
        guard let items, !isFindingDuplicates else { return }
        isFindingDuplicates = true
        duplicates = nil
        duplicatesTask = Task {
            duplicates = await PhotoDuplicates.groups(in: items) { await library.fingerprint($0) }
            isFindingDuplicates = false
        }
    }

    func toggle(_ item: PhotoItem) {
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    /// Selects everything on the current tab; on Duplicates, every copy but the oldest.
    func selectAll() {
        if tab == .duplicates {
            selection = Set((duplicates ?? []).flatMap { $0.dropFirst().map(\.id) })
        } else {
            selection = Set(shown.map(\.id))
        }
    }

    func deleteSelected() {
        let ids = Array(selection)
        guard !ids.isEmpty, !isDeleting else { return }
        isDeleting = true
        deleteTask = Task {
            do {
                try await library.delete(ids)
                let gone = Set(ids)
                items?.removeAll { gone.contains($0.id) }
                duplicates = duplicates?.map { $0.filter { !gone.contains($0.id) } }.filter { $0.count > 1 }
                selection.subtract(gone)
            } catch {
                errorMessage = error.localizedDescription
            }
            isDeleting = false
        }
    }

    func thumbnail(_ id: String, side: CGFloat) async -> NSImage? {
        if let image = thumbnails.object(forKey: id as NSString) { return image }
        let image = await library.thumbnail(id, side: side)
        if let image { thumbnails.setObject(image, forKey: id as NSString) }
        return image
    }
}
