import Foundation
import Observation

/// Installer Packages: each package from outside Apple that macOS's Installer put on this Mac,
/// with what it installed that's still there and its receipt. Only receipts of packages with
/// nothing else left start ticked. Moving uses the Applications section's Trash and Put Back;
/// moving a receipt is what makes macOS forget the package, and Put Back brings it back.
@Observable
final class PackagesModel {
    private(set) var packages: [InstallerPackage] = []
    private(set) var sizes: [URL: Int64] = [:]
    private(set) var isFinding = false
    private(set) var hasFound = false
    /// The ticked rows, which Move to Trash moves.
    var chosen: Set<URL> = []

    let apps: AppsModel
    @ObservationIgnored private let receipts: URL
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let runner: any CommandRunning
    @ObservationIgnored private var task: Task<Void, Never>?

    init(
        apps: AppsModel,
        receipts: URL = PackageFinder.receiptsFolder,
        root: URL = URL(fileURLWithPath: "/"),
        runner: any CommandRunning = ProcessRunner(timeout: .seconds(15))
    ) {
        self.apps = apps
        self.receipts = receipts
        self.root = root
        self.runner = runner
    }

    var files: [PackageFile] { packages.flatMap(\.files) }

    /// Looks again: reads each receipt, asks pkgutil what it installed, then measures.
    func find() {
        task?.cancel()
        isFinding = true
        task = Task {
            var found: [InstallerPackage] = []
            for (package, prefix) in await Self.receipts(in: receipts) {
                let output = await runner.run(.pkgutil, ["--files", package.id])
                let listed = output?.status == 0 ? output?.text.split(separator: "\n").map(String.init) ?? [] : []
                found.append(await Self.resolve(package, prefix: prefix, listed: listed, root: root))
            }
            guard !Task.isCancelled else { return }
            packages = found.compactMap { package in
                guard !apps.isHiddenInDryRun(package.receipt) else { return nil }
                var package = package
                package.files.removeAll { apps.isHiddenInDryRun($0.url) }
                return package
            }
            sizes = [:]
            // A receipt with nothing else left is only a stale record.
            chosen = Set(packages.filter { $0.files.allSatisfy(\.isReceipt) }.map(\.receipt))
            isFinding = false
            hasFound = true
            let measured = packages.flatMap { $0.files.filter { !$0.isReceipt }.map(\.url) + $0.receiptFiles }
            await Measuring.sizes(of: measured) { batch in
                sizes.merge(batch) { $1 }
            }
        }
    }

    /// Waits for the search and the sizes, for tests.
    func waitForFinding() async {
        await task?.value
    }

    func size(of file: PackageFile) -> Int64? {
        guard file.isReceipt else { return sizes[file.url] }
        let parts = [file.url, file.url.deletingPathExtension().appendingPathExtension("bom")]
        guard let plist = sizes[parts[0]] else { return nil }
        return plist + (sizes[parts[1]] ?? 0)
    }

    func size(of package: InstallerPackage) -> Int64? {
        total(of: package.files)
    }

    var totalSize: Int64? { total(of: files) }

    var chosenSize: Int64 {
        files.filter { chosen.contains($0.url) }.reduce(0) { $0 + (size(of: $1) ?? 0) }
    }

    /// How many packages have a ticked row.
    var chosenPackageCount: Int {
        packages.filter { $0.files.contains { chosen.contains($0.url) } }.count
    }

    /// Whether a ticked row is an app, which should be quit first.
    var choosesApp: Bool {
        files.contains { chosen.contains($0.url) && $0.url.pathExtension == "app" }
    }

    /// Moves the ticked rows to the Trash, each receipt with its .bom, as one removal for Put
    /// Back, then looks again.
    func remove() async {
        let ticked = packages.flatMap { package in
            package.files.filter { chosen.contains($0.url) }.flatMap { file in
                file.isReceipt
                    ? package.receiptFiles.map { Leftover(url: $0, kind: .support, needsAdmin: file.needsAdmin) }
                    : [file.leftover]
            }
        }
        guard !ticked.isEmpty else { return }
        // Each row was worked out to hold only what its package installed, so its own folder is
        // the one place an administrator may move it from.
        let folders = Set(ticked.map { $0.url.deletingLastPathComponent() })
        await apps.moveToTrash(
            ticked,
            label: String(localized: "Installer Packages"),
            prompt: String(localized: "Sammy wants to move what installer packages put on this Mac to the Trash."),
            safeFolders: Array(folders)
        )
        find()
    }

    private func total(of files: [PackageFile]) -> Int64? {
        var sum: Int64 = 0
        for file in files {
            guard let size = size(of: file) else { return nil }
            sum += size
        }
        return sum
    }

    @concurrent private static func receipts(in folder: URL) async -> [(package: InstallerPackage, prefix: String)] {
        PackageFinder.receipts(in: folder)
    }

    @concurrent private static func resolve(_ package: InstallerPackage, prefix: String, listed: [String], root: URL) async -> InstallerPackage {
        var package = package
        package.files = PackageFinder.owned(listed, prefix: prefix, root: root).map { url in
            PackageFile(url: url, needsAdmin: LeftoverFinder.needsAdmin(url))
        } + [PackageFile(url: package.receipt, needsAdmin: LeftoverFinder.needsAdmin(package.receipt), isReceipt: true)]
        return package
    }
}
