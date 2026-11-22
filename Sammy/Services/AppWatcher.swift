import CoreServices
import Foundation

/// Tells Sammy when the app folders change. It waits until they've been quiet for a few
/// seconds, so an app being updated or copied in reads as one change, not a departure.
protocol AppWatching: AnyObject {
    func start(_ folders: [URL], onChange: @escaping @MainActor () -> Void)
    func stop()
}

/// Watches with FSEvents, which costs nothing while nothing changes.
final class AppWatcher: AppWatching {
    private var stream: FSEventStreamRef?
    private var onChange: (@MainActor () -> Void)?
    private var settling: Task<Void, Never>?
    private let quietPeriod: Duration

    init(quietPeriod: Duration = .seconds(3)) {
        self.quietPeriod = quietPeriod
    }

    func start(_ folders: [URL], onChange: @escaping @MainActor () -> Void) {
        stop()
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            // The stream runs on the main queue.
            MainActor.assumeIsolated {
                Unmanaged<AppWatcher>.fromOpaque(info).takeUnretainedValue().changed()
            }
        }
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, folders.map(\.path) as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0, FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    func stop() {
        settling?.cancel()
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func changed() {
        settling?.cancel()
        settling = Task { [weak self, quietPeriod] in
            try? await Task.sleep(for: quietPeriod)
            guard !Task.isCancelled else { return }
            self?.onChange?()
        }
    }
}
