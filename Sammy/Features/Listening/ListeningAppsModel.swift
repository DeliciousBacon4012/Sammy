import Foundation
import Observation

/// Privacy › Listening Apps: programs waiting for connections, the ones the network can reach first.
@Observable
final class ListeningAppsModel {
    private(set) var apps: [ListeningApp] = []
    private(set) var isReading = false
    private(set) var hasRead = false
    private(set) var failed = false

    @ObservationIgnored private let reader: ListeningAppsReader

    init(reader: ListeningAppsReader) {
        self.reader = reader
    }

    var reachable: [ListeningApp] { apps.filter(\.isReachable) }
    var localOnly: [ListeningApp] { apps.filter { !$0.isReachable } }

    func read() async {
        guard !isReading else { return }
        isReading = true
        let found = await reader.read()
        failed = found == nil
        apps = found ?? []
        isReading = false
        hasRead = true
    }
}
