import Foundation

/// Measures files a few at a time off the main thread, handing sizes over in small batches so
/// lists redraw a handful of times rather than once per item.
enum Measuring {
    /// Enough to finish quickly, few enough to leave the disk to everything else.
    private static let atOnce = 4

    static func sizes(of urls: [URL], update: ([URL: Int64]) -> Void) async {
        await withTaskGroup(of: (URL, Int64).self) { group in
            var queue = urls.makeIterator()
            for _ in 0..<atOnce {
                guard let url = queue.next() else { break }
                group.addTask { (url, await size(of: url)) }
            }
            var batch: [URL: Int64] = [:]
            for await (url, size) in group {
                batch[url] = size
                if batch.count >= 8, !Task.isCancelled {
                    update(batch)
                    batch.removeAll()
                }
                if let next = queue.next() {
                    group.addTask { (next, await Self.size(of: next)) }
                }
            }
            if !Task.isCancelled, !batch.isEmpty { update(batch) }
        }
    }

    @concurrent private static func size(of url: URL) async -> Int64 {
        AppScanner.size(of: url)
    }
}
