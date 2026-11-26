import Foundation
import Observation

/// Privacy › Startup Items: what opens at login or runs in the background, read from macOS's
/// own list, grouped by kind.
@Observable
final class StartupItemsModel {
    private(set) var items: [StartupItem] = []
    private(set) var isReading = false
    private(set) var hasRead = false
    /// The list couldn't be read.
    private(set) var failed = false

    @ObservationIgnored private let reader: StartupItemsReader
    @ObservationIgnored private var reading: Task<Void, Never>?

    init(reader: StartupItemsReader) {
        self.reader = reader
    }

    /// The items by kind, in the order the kinds are listed, each by name.
    var sections: [(kind: StartupItem.Kind, items: [StartupItem])] {
        StartupItem.Kind.allCases.compactMap { kind in
            let items = items.filter { $0.kind == kind }
            return items.isEmpty ? nil : (kind, items)
        }
    }

    var unsigned: [StartupItem] { items.filter { !$0.isSigned } }

    /// Reads the list, or waits for the read already going.
    func read() async {
        let task = reading ?? Task {
            isReading = true
            let found = await reader.read()
            failed = found == nil
            items = (found ?? []).sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
            isReading = false
            hasRead = true
            reading = nil
        }
        reading = task
        await task.value
    }
}
