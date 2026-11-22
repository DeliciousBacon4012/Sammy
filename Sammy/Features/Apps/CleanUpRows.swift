import AppKit
import SwiftUI

/// One file in Clean Up, with a box to tick it for the Trash.
struct LeftoverRow: View {
    let item: Leftover
    let size: Int64?
    let reason: String?
    @Binding var isChosen: Bool
    /// Orphaned Files explains its doubts per group instead.
    var notesPartialMatch = true
    /// Shown instead of the file name, for folders better known by what they hold.
    var title: String?
    /// Shown instead of the kind of folder.
    var detail: String?

    var body: some View {
        Toggle(isOn: $isChosen) {
            HStack(spacing: Design.spacingS) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                    .resizable()
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title ?? item.url.lastPathComponent)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(detail == nil ? 1 : 2)
                }
                Spacer(minLength: Design.spacingXS)
                if item.needsAdmin {
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Needs an administrator password")
                        .accessibilityLabel("Needs an administrator password")
                }
                if reason == nil {
                    SizeText(size: size)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .toggleStyle(.checkbox)
        .disabled(reason != nil)
        .help(item.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }
    }

    private var caption: String {
        if let detail { return detail }
        // System folders say so, beside the same kinds in the user's Library.
        var parts = [item.url.path.hasPrefix("/Library/") ? String(localized: "System \(item.kind.title)") : item.kind.title]
        if item.isPartial, notesPartialMatch { parts.append(String(localized: "Partial match")) }
        if let reason { parts.append(reason) }
        return parts.joined(separator: " · ")
    }
}

/// Every Move to Trash, newest first, with Put Back.
struct RemovedList: View {
    let model: AppsModel
    /// Runs after something comes back, so the screen showing it can look again.
    var afterPutBack: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Removed")
                .font(.headline)
                .padding([.horizontal, .top], Design.spacingL)
                .padding(.bottom, Design.spacingS)
            if model.removals.isEmpty {
                Text("Apps and files Sammy moves to the Trash show here, so you can put them back.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding([.horizontal, .bottom], Design.spacingL)
            } else {
                List(model.removals.reversed()) { removal in
                    HStack(spacing: Design.spacingM) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(removal.appName)
                            Text("\(removal.items.count) items · \(removal.date.formatted(.relative(presentation: .named)))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Put Back") {
                            Task {
                                await model.putBack(removal)
                                afterPutBack()
                            }
                        }
                            .disabled(model.isRemoving)
                    }
                    .accessibilityElement(children: .combine)
                }
                .frame(minHeight: 120, maxHeight: 320)
            }
        }
        .frame(width: 340)
        .capsuleControls()
    }
}

/// A size, or a quiet placeholder while it's measured.
struct SizeText: View {
    let size: Int64?

    var body: some View {
        if let size {
            Text(size.formatted(.byteCount(style: .file)))
                .monospacedDigit()
        } else {
            Text("Measuring…")
        }
    }
}
