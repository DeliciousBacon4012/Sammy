import Foundation
import Observation

/// Privacy › Wi-Fi Networks: every network this Mac has saved, which together show where it has
/// been, and forgetting the ones picked. A dry run asks the dry-run administrator and only
/// removes them from the list shown.
@Observable
final class WiFiNetworksModel {
    private(set) var networks: [String] = []
    /// The Wi-Fi device, or nil when the Mac has none.
    private(set) var device: String?
    private(set) var isReading = false
    private(set) var hasRead = false
    private(set) var isForgetting = false
    var selection: Set<String> = []
    var errorMessage: String?

    @ObservationIgnored private let service: WiFiNetworks
    @ObservationIgnored let isDryRun: Bool

    init(service: WiFiNetworks, isDryRun: Bool) {
        self.service = service
        self.isDryRun = isDryRun
    }

    func read() async {
        guard !isReading else { return }
        isReading = true
        device = await service.device()
        if let device {
            networks = await service.saved(on: device) ?? []
        } else {
            networks = []
        }
        selection.formIntersection(networks)
        isReading = false
        hasRead = true
    }

    /// Forgets the networks after one password, then reads the list again.
    func forget(_ names: Set<String>) async {
        guard let device, !isForgetting else { return }
        let picked = networks.filter(names.contains)
        guard !picked.isEmpty else { return }
        isForgetting = true
        defer { isForgetting = false }
        do {
            let results = try await service.forget(picked, on: device)
            let kept = zip(picked, results).filter { !$0.1 }.map(\.0)
            if !kept.isEmpty {
                errorMessage = String(localized: "macOS didn't forget \(kept.formatted(.list(type: .and))).")
            }
            if isDryRun {
                let gone = Set(picked).subtracting(kept)
                networks.removeAll(where: gone.contains)
                selection.subtract(gone)
                return
            }
        } catch AdminError.canceled {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
        isForgetting = false
        await read()
    }
}
