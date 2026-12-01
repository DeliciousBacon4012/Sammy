import AppKit
import CryptoKit
import Foundation
import Photos
import UniformTypeIdentifiers

nonisolated enum PhotoKind: Hashable, Sendable {
    case photo, video, screenshot
}

/// One photo or video in the library: what it is, when it was taken, and how big its original is.
nonisolated struct PhotoItem: Identifiable, Hashable, Sendable {
    /// Photos' local identifier, or the file's path in a stand-in library.
    let id: String
    let kind: PhotoKind
    let created: Date?
    /// The original's size, when Photos knows it.
    let size: Int64?
    /// Seconds, for videos.
    let duration: TimeInterval
    let pixelWidth: Int
    let pixelHeight: Int
}

nonisolated enum PhotoAccess: Sendable {
    /// macOS hasn't asked yet. Sammy asks only when Allow Access is clicked.
    case notAsked
    case allowed
    case denied
}

/// The Photos library, or a stand-in for tests and dry runs.
protocol PhotoLibrary {
    var access: PhotoAccess { get }
    /// Shows macOS's permission prompt.
    func requestAccess() async -> PhotoAccess
    func items() async -> [PhotoItem]
    func thumbnail(_ id: String, side: CGFloat) async -> NSImage?
    /// SHA-256 of the original, when it's on this Mac. Nothing is downloaded from iCloud.
    func fingerprint(_ id: String) async -> String?
    /// A copy that fits in `side` pixels, for comparing how photos look. Nothing is downloaded.
    func smallImage(_ id: String, side: CGFloat) async -> CGImage?
    /// Moves the items to Recently Deleted.
    func delete(_ ids: [String]) async throws
}

nonisolated enum PhotoDuplicates {
    /// Items whose originals are exactly the same, most space to win back first, oldest first
    /// in each group. Only items of the same size and dimensions are fingerprinted.
    static func groups(in items: [PhotoItem], fingerprint: (String) async -> String?) async -> [[PhotoItem]] {
        struct Key: Hashable { let size: Int64, width: Int, height: Int }
        let candidates = Dictionary(grouping: items.filter { ($0.size ?? 0) > 0 }) { Key(size: $0.size!, width: $0.pixelWidth, height: $0.pixelHeight) }
            .values.filter { $0.count > 1 }
        var groups: [[PhotoItem]] = []
        for candidate in candidates {
            if Task.isCancelled { break }
            var byHash: [String: [PhotoItem]] = [:]
            for item in candidate {
                if let hash = await fingerprint(item.id) { byHash[hash, default: []].append(item) }
            }
            groups += byHash.values.filter { $0.count > 1 }.map { $0.sorted { ($0.created ?? .distantFuture) < ($1.created ?? .distantFuture) } }
        }
        return groups.sorted { extra($0) > extra($1) }
    }

    /// What removing every item but the first would win back.
    static func extra(_ group: [PhotoItem]) -> Int64 {
        group.dropFirst().reduce(0) { $0 + ($1.size ?? 0) }
    }
}

/// The real Photos library through PhotoKit. Nothing is read until access is allowed, and
/// Sammy never asks for it on its own.
final class LivePhotoLibrary: PhotoLibrary {
    var access: PhotoAccess {
        Self.access(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    func requestAccess() async -> PhotoAccess {
        Self.access(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
    }

    func items() async -> [PhotoItem] {
        await Self.read()
    }

    func thumbnail(_ id: String, side: CGFloat) async -> NSImage? {
        await image(id, size: CGSize(width: side * 2, height: side * 2), mode: .aspectFill, resize: .fast).map { NSImage(cgImage: $0, size: .zero) }
    }

    func smallImage(_ id: String, side: CGFloat) async -> CGImage? {
        await image(id, size: CGSize(width: side, height: side), mode: .aspectFit, resize: .exact)
    }

    /// Photos' own copy at about this size, from what's on this Mac.
    private func image(_ id: String, size: CGSize, mode: PHImageContentMode, resize: PHImageRequestOptionsResizeMode) async -> CGImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = resize
        options.isNetworkAccessAllowed = false
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: mode, options: options) { image, _ in
                continuation.resume(returning: image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            }
        }
    }

    func fingerprint(_ id: String) async -> String? {
        await Self.hash(id)
    }

    func delete(_ ids: [String]) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil))
        }
    }

    private nonisolated static func access(_ status: PHAuthorizationStatus) -> PhotoAccess {
        switch status {
        case .authorized, .limited: .allowed
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    @concurrent private nonisolated static func read() async -> [PhotoItem] {
        var items: [PhotoItem] = []
        let assets = PHAsset.fetchAssets(with: nil)
        items.reserveCapacity(assets.count)
        assets.enumerateObjects { asset, _, stop in
            if Task.isCancelled { stop.pointee = true }
            let kind: PhotoKind = asset.mediaType == .video ? .video : asset.mediaSubtypes.contains(.photoScreenshot) ? .screenshot : .photo
            items.append(PhotoItem(id: asset.localIdentifier, kind: kind, created: asset.creationDate, size: original(of: asset).flatMap(size), duration: asset.duration, pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight))
        }
        return items
    }

    private nonisolated static func original(of asset: PHAsset) -> PHAssetResource? {
        let resources = PHAssetResource.assetResources(for: asset)
        let types: [PHAssetResourceType] = asset.mediaType == .video ? [.video, .fullSizeVideo] : [.photo, .fullSizePhoto]
        return resources.first { types.contains($0.type) } ?? resources.first
    }

    /// PhotoKit keeps each original's size without a public property for it.
    private nonisolated static func size(of resource: PHAssetResource) -> Int64? {
        guard resource.responds(to: NSSelectorFromString("fileSize")) else { return nil }
        return (resource.value(forKey: "fileSize") as? NSNumber)?.int64Value
    }

    @concurrent private nonisolated static func hash(_ id: String) async -> String? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject, let resource = original(of: asset) else { return nil }
        final class Hasher: @unchecked Sendable { var sha = SHA256() }
        let hasher = Hasher()
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        return await withCheckedContinuation { continuation in
            PHAssetResourceManager.default().requestData(for: resource, options: options) { data in
                hasher.sha.update(data: data)
            } completionHandler: { error in
                continuation.resume(returning: error == nil ? hasher.sha.finalize().map { String(format: "%02x", $0) }.joined() : nil)
            }
        }
    }
}

/// A folder of files that stands in for the Photos library in tests and dry runs. Movies are
/// videos and files with "Screenshot" in their name are screenshots. Deleting moves files to
/// the given Trash.
final class FolderPhotoLibrary: PhotoLibrary {
    private(set) var access: PhotoAccess
    private let root: URL?
    private let trash: any Trashing

    init(root: URL?, access: PhotoAccess = .allowed, trash: any Trashing) {
        self.root = root
        self.access = access
        self.trash = trash
    }

    func requestAccess() async -> PhotoAccess {
        if access == .notAsked { access = .allowed }
        return access
    }

    func items() async -> [PhotoItem] {
        guard access == .allowed, let root else { return [] }
        return await Self.read(root)
    }

    func thumbnail(_ id: String, side: CGFloat) async -> NSImage? {
        NSImage(contentsOfFile: id) ?? NSWorkspace.shared.icon(forFile: id)
    }

    func fingerprint(_ id: String) async -> String? {
        FileHasher.hash(URL(fileURLWithPath: id))
    }

    func smallImage(_ id: String, side: CGFloat) async -> CGImage? {
        await Self.smallImage(URL(fileURLWithPath: id), side: side)
    }

    @concurrent private nonisolated static func smallImage(_ url: URL, side: CGFloat) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    func delete(_ ids: [String]) async throws {
        for id in ids { _ = try trash.trash(URL(fileURLWithPath: id)) }
    }

    @concurrent private nonisolated static func read(_ root: URL) async -> [PhotoItem] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .creationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        return files.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return nil }
            let isMovie = UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true
            let kind: PhotoKind = isMovie ? .video : url.lastPathComponent.localizedCaseInsensitiveContains("Screenshot") ? .screenshot : .photo
            var width = 0, height = 0
            if !isMovie, let source = CGImageSourceCreateWithURL(url as CFURL, nil), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
                height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
            }
            return PhotoItem(id: url.path, kind: kind, created: values.creationDate, size: values.fileSize.map(Int64.init), duration: 0, pixelWidth: width, pixelHeight: height)
        }
    }
}
