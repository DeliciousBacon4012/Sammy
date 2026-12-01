import CoreML
import Foundation
import Vision

/// Vision on the Neural Engine sometimes refuses while other work is using it: macOS's own
/// photo analysis, another Sammy feature, another app, or tests side by side. Waiting rarely
/// helps, so after a few quick tries the requests run once more on the CPU, which is slower but
/// always there. A problem with the picture itself fails at once: trying again can't fix it.
/// Callers run off the main thread, so the short waits block nothing the user sees.
nonisolated enum VisionRetry {
    static func perform<T>(_ requests: [VNRequest], _ work: () throws -> T) throws -> T {
        for attempt in 1...3 {
            do {
                return try work()
            } catch let error where isBusy(error) {
                Thread.sleep(forTimeInterval: 0.3 * Double(attempt))
            }
        }
        useCPU(for: requests)
        return try work()
    }

    /// Whether the error could be the Neural Engine being busy or failing to start, rather than
    /// something about the picture or the request.
    static func isBusy(_ error: any Error) -> Bool {
        let error = error as NSError
        guard error.domain == VNErrorDomain else { return true }
        switch VNErrorCode(rawValue: error.code) {
        case .requestCancelled, .invalidFormat, .invalidImage, .invalidArgument, .invalidOption,
             .missingOption, .notImplemented, .unsupportedRequest, .unsupportedRevision, .invalidModel:
            return false
        default:
            return true
        }
    }

    /// Moves every stage of each request to the CPU.
    private static func useCPU(for requests: [VNRequest]) {
        guard let cpu = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { true } else { false } }) else { return }
        for request in requests {
            guard let stages = try? request.supportedComputeStageDevices else { continue }
            for (stage, devices) in stages where devices.contains(cpu) {
                request.setComputeDevice(cpu, for: stage)
            }
        }
    }
}
