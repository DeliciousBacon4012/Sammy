import SwiftUI

/// Installer Packages: one section per package, with what it installed that's still there and
/// its receipt. Only receipts of packages with nothing else left start ticked.
struct PackagesView: View {
    @Bindable var model: PackagesModel

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if !model.packages.isEmpty {
                    CleanUpBar(
                        summary: summary,
                        isBusy: model.isFinding || model.apps.isRemoving,
                        canMove: !model.chosen.isEmpty,
                        title: title,
                        message: message
                    ) {
                        await model.remove()
                    }
                }
            }
            .animation(.response, value: model.packages)
            .navigationSubtitle(subtitle)
            .cleanUpToolbar(apps: model.apps, isFinding: model.isFinding, help: "Look for installer packages again (⌘R)") { model.find() }
            .task {
                if !model.hasFound, !model.isFinding { model.find() }
            }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasFound {
            ProgressView("Looking for Installer Packages…")
        } else if model.packages.isEmpty {
            ContentUnavailableView {
                Label("No Installer Packages", systemImage: "checkmark.circle")
                    .bounceOnAppear()
            } description: {
                Text("Only Apple's installers have left receipts on this Mac.")
            } actions: {
                Button("Look Again") { model.find() }
            }
        } else {
            List {
                ForEach(model.packages) { package in
                    Section {
                        ForEach(package.files) { file in
                            LeftoverRow(
                                item: file.leftover,
                                size: model.size(of: file),
                                reason: nil,
                                isChosen: chosen(file),
                                title: file.isReceipt ? String(localized: "Installer Receipt") : nil,
                                detail: detail(of: file)
                            )
                        }
                    } header: {
                        CleanUpHeader(
                            title: package.id,
                            notes: notes(for: package),
                            size: model.size(of: package),
                            isChosen: package.files.map(chosen)
                        )
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func chosen(_ file: PackageFile) -> Binding<Bool> {
        Binding(
            get: { model.chosen.contains(file.url) },
            set: { ticked in
                if ticked { model.chosen.insert(file.url) } else { model.chosen.remove(file.url) }
            }
        )
    }

    private func detail(of file: PackageFile) -> String {
        if file.isReceipt { return String(localized: "How macOS remembers the package. Moving it makes macOS forget it.") }
        return file.url.deletingLastPathComponent().path
    }

    private func notes(for package: InstallerPackage) -> [String] {
        var line: [String] = []
        if let version = package.version { line.append(String(localized: "Version \(version)")) }
        if let date = package.date { line.append(String(localized: "Installed \(date.formatted(date: .abbreviated, time: .omitted))")) }
        var notes = line.isEmpty ? [] : [line.joined(separator: " · ")]
        if package.files.allSatisfy(\.isReceipt) {
            notes.append(String(localized: "Nothing it installed is left, only its receipt"))
        }
        return notes
    }

    private var summary: String {
        if model.chosen.isEmpty { return String(localized: "Nothing ticked") }
        let size = model.chosenSize.formatted(.byteCount(style: .file))
        return model.chosenPackageCount == 1
            ? String(localized: "\(model.chosen.count) items from 1 package · \(size)")
            : String(localized: "\(model.chosen.count) items from \(model.chosenPackageCount) packages · \(size)")
    }

    private var subtitle: String {
        guard model.hasFound else { return String(localized: "Looking…") }
        let count = model.packages.count == 1 ? String(localized: "1 package") : String(localized: "\(model.packages.count) packages")
        guard let total = model.totalSize else { return String(localized: "\(count) · Measuring…") }
        return "\(count) · \(total.formatted(.byteCount(style: .file)))"
    }

    private var title: String {
        model.chosen.count == 1
            ? String(localized: "Move 1 item to the Trash?")
            : String(localized: "Move \(model.chosen.count) items to the Trash?")
    }

    private var message: String {
        var parts = [String(localized: "\(model.chosenSize.formatted(.byteCount(style: .file))) in all. Put them back from Removed in the toolbar until the Trash is emptied.")]
        if model.choosesApp {
            parts.append(String(localized: "Quit the apps first, so nothing is moved while it's open."))
        }
        if model.files.contains(where: { $0.needsAdmin && model.chosen.contains($0.url) }) {
            parts.append(String(localized: "Items in system folders need an administrator password."))
        }
        return parts.joined(separator: " ")
    }
}
