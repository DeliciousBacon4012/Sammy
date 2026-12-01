import Foundation
import Observation

/// Developer Files: build products, caches, simulators that can't run, and downloaded packages,
/// by the tool that made them. Moving them uses the Applications section's Trash and Put Back.
@Observable
final class DeveloperFilesModel {
    private(set) var items: [DeveloperItem] = []
    private(set) var sizes: [URL: Int64] = [:]
    private(set) var isFinding = false
    private(set) var hasFound = false
    /// The ticked items, which Move to Trash moves.
    var chosen: Set<URL> = []
    /// Moving Xcode's folders while it's open can break a build in progress. Checked before asking.
    private(set) var xcodeIsOpen = false

    let apps: AppsModel
    @ObservationIgnored private let home: URL
    /// Runs simctl, or nil when Xcode's simulators aren't installed.
    @ObservationIgnored private let simulators: (any CommandRunning)?
    @ObservationIgnored private var task: Task<Void, Never>?

    static let xcodeID = "com.apple.dt.Xcode"

    init(
        apps: AppsModel,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        simulators: (any CommandRunning)? = FileManager.default.isExecutableFile(atPath: Tool.simctl.rawValue)
            ? ProcessRunner(timeout: .seconds(15)) : nil
    ) {
        self.apps = apps
        self.home = home
        self.simulators = simulators
    }

    /// The items by tool, in the order the tools are listed.
    var sections: [(kind: DeveloperItem.Kind, items: [DeveloperItem])] {
        DeveloperItem.Kind.allCases.compactMap { kind in
            let items = items.filter { $0.kind == kind }
            return items.isEmpty ? nil : (kind, items)
        }
    }

    /// Looks again: asks simctl which simulators can't run, checks each folder, then measures.
    func find() {
        task?.cancel()
        isFinding = true
        task = Task {
            let output = await simulators?.run(.simctl, ["list", "devices", "unavailable", "-j"])
            let found = await Self.find(home: home, simctl: output?.status == 0 ? output?.text : nil)
            guard !Task.isCancelled else { return }
            items = found.filter { !apps.isHiddenInDryRun($0.url) }
            sizes = [:]
            chosen = Set(items.filter { !$0.keepsByDefault }.map(\.url))
            isFinding = false
            hasFound = true
            await Measuring.sizes(of: items.map(\.url)) { batch in
                sizes.merge(batch) { $1 }
            }
        }
    }

    /// Waits for the search and the sizes, for tests.
    func waitForFinding() async {
        await task?.value
    }

    func size(of kind: DeveloperItem.Kind) -> Int64? {
        total(of: items.filter { $0.kind == kind })
    }

    var totalSize: Int64? { total(of: items) }

    var chosenSize: Int64 {
        items.filter { chosen.contains($0.url) }.reduce(0) { $0 + (sizes[$1.url] ?? 0) }
    }

    /// Notes whether Xcode is open, right before asking to move its folders.
    func checkXcode() async {
        xcodeIsOpen = await apps.isRunning(Self.xcodeID)
    }

    /// Moves the ticked items to the Trash, recorded as one removal for Put Back, then looks again.
    func remove() async {
        let ticked = items.filter { chosen.contains($0.url) }
        guard !ticked.isEmpty else { return }
        await apps.moveToTrash(
            ticked.map(\.leftover),
            label: String(localized: "Developer Files"),
            prompt: String(localized: "Sammy wants to move developer files to the Trash.")
        )
        find()
    }

    private func total(of items: [DeveloperItem]) -> Int64? {
        guard items.allSatisfy({ sizes[$0.url] != nil }) else { return nil }
        return items.reduce(0) { $0 + (sizes[$1.url] ?? 0) }
    }

    @concurrent private static func find(home: URL, simctl: String?) async -> [DeveloperItem] {
        let simulators = simctl.map { DeveloperFiles.unavailableSimulators(fromJSON: $0, home: home) } ?? []
        return DeveloperFiles.find(home: home, unavailableSimulators: simulators)
    }
}
