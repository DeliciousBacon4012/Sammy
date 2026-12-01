import CoreAudio
import CoreMediaIO
import Darwin
import Foundation

/// A program using a microphone: its process and where it lives.
nonisolated struct MicrophoneUser: Hashable, Sendable {
    let pid: pid_t
    let path: String

    /// The outermost app it belongs to, so a browser's helper counts as the browser, or the
    /// program's own name.
    var appName: String {
        let parts = path.split(separator: "/")
        if let app = parts.first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        return parts.last.map(String.init) ?? path
    }

    /// Siri's and Dictation's listeners keep the microphone open all the time.
    var isSystemListener: Bool {
        path.hasPrefix("/System/Library/") || path.hasPrefix("/usr/")
    }
}

/// Whether a camera is on, and which programs are using a microphone, as any app can read
/// them without permission. macOS doesn't say which app has the camera.
nonisolated struct MediaState: Equatable, Sendable {
    var cameraOn = false
    var microphoneUsers: [MicrophoneUser] = []

    var microphoneOn: Bool { !microphoneUsers.isEmpty }
    var microphoneApps: [String] {
        var seen = Set<String>()
        return microphoneUsers.map(\.appName).filter { seen.insert($0).inserted }
    }
}

nonisolated enum MediaDevices {
    /// Reads both. Takes well under a millisecond.
    static func read() -> MediaState {
        MediaState(cameraOn: cameras().contains(where: isRunning), microphoneUsers: microphoneUsers())
    }

    private static func microphoneUsers() -> [MicrophoneUser] {
        let processes: [AudioObjectID] = audioValues(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        return processes.compactMap { process in
            let input: [UInt32] = audioValues(process, kAudioProcessPropertyIsRunningInput)
            guard input.first == 1, let pid = (audioValues(process, kAudioProcessPropertyPID) as [pid_t]).first,
                  let path = path(of: pid) else { return nil }
            let user = MicrophoneUser(pid: pid, path: path)
            return user.isSystemListener ? nil : user
        }
    }

    private static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func audioValues<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [T] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size >= MemoryLayout<T>.stride else { return [] }
        let count = Int(size) / MemoryLayout<T>.stride
        let pointer = UnsafeMutablePointer<T>.allocate(capacity: count)
        defer { pointer.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, pointer) == noErr else { return [] }
        return Array(UnsafeBufferPointer(start: pointer, count: Int(size) / MemoryLayout<T>.stride))
    }

    private static func cameras() -> [CMIOObjectID] {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, &size) == 0, size > 0 else { return [] }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, size, &used, &devices) == 0 else { return [] }
        return devices
    }

    private static func isRunning(_ camera: CMIOObjectID) -> Bool {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
        )
        var running: UInt32 = 0
        var used: UInt32 = 0
        return CMIOObjectGetPropertyData(camera, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &running) == 0 && running != 0
    }
}
