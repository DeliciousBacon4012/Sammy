import Foundation
import Observation

/// Privacy › Startup Items: what opens at login or runs in the background, read from macOS's
/// own list, grouped by kind, with a switch for the agents and daemons Sammy can turn off.
@Observable
final class StartupItemsModel {
    private(set) var items: [StartupItem] = []
    private(set) var isReading = false
    private(set) var hasRead = false
    /// The list couldn't be read.
    private(set) var failed = false
    /// Items being turned off or on, by ID.
    private(set) var changing: Set<String> = []
    var errorMessage: String?

    @ObservationIgnored private let reader: StartupItemsReader
    @ObservationIgnored private let switcher: StartupSwitch
    @ObservationIgnored private var reading: Task<Void, Never>?

    init(reader: StartupItemsReader, switcher: StartupSwitch) {
        self.reader = reader
        self.switcher = switcher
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

    /// Turns an item off or back on, then reads the list again to show what launchd has now.
    /// A dry run changes nothing, so it shows the change in the list until the next read.
    func set(_ item: StartupItem, on: Bool) async {
        guard item.canSwitch, !changing.contains(item.id) else { return }
        changing.insert(item.id)
        defer { changing.remove(item.id) }
        do {
            try await switcher.set(item, on: on)
            if switcher.isDryRun {
                if let index = items.firstIndex(where: { $0.id == item.id }) { items[index].isDisabledByLaunchd = !on }
            } else {
                await read()
            }
        } catch AdminError.canceled {
            // The password dialog was closed; nothing changed.
        } catch {
            errorMessage = on
                ? String(localized: "\(item.displayName) couldn't be turned on.")
                : String(localized: "\(item.displayName) couldn't be turned off.")
        }
    }
}
