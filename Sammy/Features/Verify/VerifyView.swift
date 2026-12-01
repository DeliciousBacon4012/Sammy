import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Files › Verify Download: drop a file to see its fingerprints and who signed it, and paste
/// the fingerprint from the download page to see whether it's the file that was published.
struct VerifyView: View {
    @Bindable var model: VerifyModel
    let virusTotal: VirusTotalModel
    @State private var choosing = false
    @State private var isTargeted = false
    @State private var sending: URL?
    @Namespace private var glass

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                model.open(url)
                return true
            } isTargeted: { isTargeted = $0 }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if model.file != nil { bar }
            }
            .animation(.response, value: model.isReading)
            .animation(.response, value: model.comparison)
            .navigationSubtitle(model.file?.lastPathComponent ?? "")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        choosing = true
                    } label: {
                        Label("Choose File…", systemImage: "doc.badge.magnifyingglass")
                    }
                    .keyboardShortcut("o")
                    .help("Choose a file to verify (⌘O)")
                }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.item]) { result in
                if case .success(let url) = result { model.open(url) }
            }
            .virusTotalUploadDialog($sending, model: virusTotal)
    }

    @ViewBuilder
    private var content: some View {
        if let file = model.file {
            Form {
                Section {
                    FileRow(file: file, size: model.size)
                }
                if model.isFolder {
                    Section("Compare") {
                        Text("An app is a folder, so it has no single fingerprint. Compare the disk image or zip it came in.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        LabeledContent("Fingerprint") {
                            TextField("Fingerprint", text: $model.pasted, prompt: Text("Paste it from the download page"), axis: .vertical)
                                .labelsHidden()
                                .font(.body.monospaced())
                                .multilineTextAlignment(.trailing)
                                .lineLimit(1...3)
                        }
                        comparisonRow
                    } header: {
                        Text("Compare")
                    } footer: {
                        Text("SHA-256, SHA-1, and MD5 are all understood. A match means it's the same file the page lists.")
                            .foregroundStyle(.secondary)
                    }
                    Section("Fingerprints") {
                        ForEach(FileHasher.Algorithm.allCases, id: \.self) { algorithm in
                            HashRow(algorithm: algorithm, hash: model.hashes?[algorithm], isMatch: model.comparison == .matches(algorithm), isReading: model.isReading, unreadable: model.unreadable)
                        }
                    }
                }
                Section {
                    signatureRows
                } header: {
                    Text("Signature")
                } footer: {
                    Text(signatureNote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    LabeledContent("VirusTotal") {
                        HStack(spacing: Design.spacingS) {
                            VirusTotalCapsule(model: virusTotal, file: file)
                            VirusTotalMenuItems(model: virusTotal, file: file) { sending = file }
                        }
                    }
                } footer: {
                    Text(virusTotal.hasKey
                        ? "Checking sends only the file's SHA-256 fingerprint. Uploading sends the file itself and asks first."
                        : "With a free VirusTotal key, Sammy can ask what dozens of scanners say about this file.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView {
                Label("Verify a Download", systemImage: "checkmark.seal")
            } description: {
                Text("Drop a file here to see its fingerprints and who signed it. Paste the fingerprint from the download page to check it's the file that was published. Nothing is sent anywhere.")
            } actions: {
                Button("Choose File…") { choosing = true }
            }
            .background(isTargeted ? Color.accentColor.opacity(0.08) : .clear)
        }
    }

    @ViewBuilder
    private var comparisonRow: some View {
        switch model.comparison {
        case .empty:
            EmptyView()
        case .notAHash:
            Label("That isn't a fingerprint. Paste 32, 40, or 64 letters and digits.", systemImage: "questionmark.circle")
                .foregroundStyle(.secondary)
        case .matches(let algorithm):
            Label(String(localized: "Matches its \(algorithm.title) fingerprint"), systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
        case .differs(let algorithm):
            Label(String(localized: "Doesn't match its \(algorithm.title) fingerprint. Don't open it, and download it again from the maker's site."), systemImage: "xmark.seal.fill")
                .foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private var signatureRows: some View {
        if let signature = model.signature {
            switch signature.kind {
            case .code, .package:
                LabeledContent("Signed By") {
                    Text(signedBy(signature))
                        .foregroundStyle(signature.isSigned ? .primary : Color.orange)
                        .textSelection(.enabled)
                }
                LabeledContent("Notarized") {
                    Text(notarized(signature))
                        .foregroundStyle(signature.notarized == false ? Color.orange : .primary)
                }
            case .archive:
                LabeledContent("Signed By", value: String(localized: "Archives aren't signed"))
            case .other:
                LabeledContent("Signed By", value: String(localized: "Documents aren't signed"))
            }
        } else {
            LabeledContent("Signed By") {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func signedBy(_ signature: DownloadSignature) -> String {
        if signature.isApple { return String(localized: "Apple") }
        if let developer = signature.developer {
            return signature.teamID.map { "\(developer) (\($0))" } ?? developer
        }
        if let team = signature.teamID { return String(localized: "Team \(team)") }
        return String(localized: "No one")
    }

    private func notarized(_ signature: DownloadSignature) -> String {
        switch signature.notarized {
        case true?: String(localized: "Yes")
        case false?: String(localized: "No")
        case nil: signature.isSigned ? String(localized: "Couldn't tell") : String(localized: "No")
        }
    }

    private var signatureNote: String {
        guard let signature = model.signature else { return " " }
        switch signature.kind {
        case .code, .package:
            if !signature.isSigned {
                return String(localized: "No developer vouches for it, so macOS will warn before it opens. Only open it if you trust where it came from.")
            }
            if signature.notarized == false {
                return String(localized: "Signed, but Apple hasn't checked it for malware, so macOS will warn before it opens.")
            }
            return String(localized: "This is who macOS will show as its maker when it opens.")
        case .archive:
            return String(localized: "Open the archive and drop the app or installer inside here to see who signed it.")
        case .other:
            return String(localized: "Only apps, disk images, and installers carry a signature.")
        }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: Design.spacingS) {
            HStack(spacing: Design.spacingS) {
                GlassSummary(text: summary, isBusy: model.isReading)
                    .glassEffectID("summary", in: glass)
                Spacer(minLength: Design.spacingS)
                Button("Choose Another…") { choosing = true }
                    .buttonStyle(.glass)
                    .glassEffectID("action", in: glass)
            }
        }
        .padding(.horizontal, Design.spacingL)
        .padding(.vertical, Design.spacingM)
    }

    private var summary: String {
        if model.isReading { return String(localized: "Reading…") }
        var parts: [String] = []
        switch model.comparison {
        case .matches: parts.append(String(localized: "Fingerprint matches"))
        case .differs: parts.append(String(localized: "Fingerprint doesn't match"))
        case .empty, .notAHash: break
        }
        if let signature = model.signature, signature.kind == .code || signature.kind == .package {
            parts.append(signature.isSigned ? String(localized: "Signed by \(signedBy(signature))") : String(localized: "Not signed"))
        }
        return parts.isEmpty ? (model.file?.lastPathComponent ?? "") : parts.joined(separator: " · ")
    }
}

/// The file's icon, name, folder, and size.
private struct FileRow: View {
    let file: URL
    let size: Int64?

    var body: some View {
        HStack(spacing: Design.spacingS) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path))
                .resizable()
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(file.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Design.spacingS)
            if let size {
                Text(size.formatted(.byteCount(style: .file)))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        }
    }
}

/// One fingerprint, selectable and with a button to copy it.
private struct HashRow: View {
    let algorithm: FileHasher.Algorithm
    let hash: String?
    let isMatch: Bool
    let isReading: Bool
    let unreadable: Bool

    var body: some View {
        LabeledContent {
            HStack(spacing: Design.spacingS) {
                if let hash {
                    Text(hash)
                        .font(.caption.monospaced())
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                        .foregroundStyle(isMatch ? Color.green : .primary)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(hash, forType: .string)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help(String(localized: "Copy the \(algorithm.title) fingerprint"))
                } else if isReading {
                    ProgressView().controlSize(.small)
                } else if unreadable {
                    Text("Couldn't read the file")
                        .foregroundStyle(.secondary)
                }
            }
        } label: {
            HStack(spacing: Design.spacingXS) {
                Text(algorithm.title)
                if isMatch {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel("Matches")
                }
            }
        }
    }
}
