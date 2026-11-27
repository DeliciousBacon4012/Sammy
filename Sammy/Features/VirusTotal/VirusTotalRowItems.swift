import AppKit
import SwiftUI

/// A row's VirusTotal answer as a capsule beside its other capsules, or a spinner while the
/// file is read, looked up, or sent. Nothing shows until the row is checked.
struct VirusTotalCapsule: View {
    let model: VirusTotalModel
    let file: URL

    /// The file as the model keeps it.
    private var key: URL { VirusTotalModel.program(for: file) }

    var body: some View {
        if model.checking.contains(key) || model.uploading.contains(key) {
            ProgressView()
                .controlSize(.mini)
                .help(model.uploading.contains(key) ? "Sending to VirusTotal…" : "Checking with VirusTotal…")
        } else if let (text, detail, isWarning) = answer {
            Text(text)
                .font(.caption)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(isWarning ? AnyShapeStyle(.orange.opacity(0.18)) : AnyShapeStyle(.quaternary), in: .capsule)
                .help(detail)
        }
    }

    private var answer: (String, String, Bool)? {
        if model.unreadable.contains(key) {
            return (String(localized: "Couldn't read it"), String(localized: "Sammy couldn't read the file to make its fingerprint."), false)
        }
        switch model.uploadFailures[key] {
        case .tooBig?: return (String(localized: "Too big to upload"), String(localized: "Sammy can send files up to 32 MB. Bigger ones can be sent from VirusTotal's website."), false)
        case .limited?: return (String(localized: "VirusTotal limit reached"), String(localized: "A free key allows 4 requests a minute and 500 a day."), false)
        case .badKey?: return (String(localized: "VirusTotal key refused"), String(localized: "Check the key in Settings › Security."), false)
        case .failed?: return (String(localized: "Upload didn't go through"), String(localized: "Try again in a moment."), false)
        case .sent?, nil: break
        }
        if model.uploaded.contains(key), model.outcomes[key] == nil {
            return (String(localized: "Sent to VirusTotal"), String(localized: "Its answer takes a few minutes. Check again later."), false)
        }
        switch model.outcomes[key] {
        case .found(let report)?:
            let text = String(localized: "VirusTotal: \(report.flagged) of \(report.total)")
            return (text, String(localized: "\(report.flagged) of \(report.total) scanners on VirusTotal call it malicious or suspicious."), report.flagged > 0)
        case .unknown?:
            return (String(localized: "Not on VirusTotal"), String(localized: "VirusTotal has never seen this file. Only its fingerprint was sent."), false)
        case .limited?:
            return (String(localized: "VirusTotal limit reached"), String(localized: "A free key allows 4 checks a minute and 500 a day."), false)
        case .badKey?:
            return (String(localized: "VirusTotal key refused"), String(localized: "Check the key in Settings › Security."), false)
        case .failed?:
            return (String(localized: "VirusTotal didn't answer"), String(localized: "Try again in a moment."), false)
        case nil:
            return nil
        }
    }
}

/// The VirusTotal items of a row's context menu: check it, open its report, or send it when
/// VirusTotal has never seen it. Without a key, a way to add one.
struct VirusTotalMenuItems: View {
    let model: VirusTotalModel
    let file: URL
    let onUpload: () -> Void

    /// The file as the model keeps it.
    private var key: URL { VirusTotalModel.program(for: file) }
    @Environment(\.openSettings) private var openSettings
    @AppStorage(AppPreference.settingsTab) private var settingsTab = SettingsTab.general

    var body: some View {
        if model.hasKey {
            Button("Check with VirusTotal") { Task { await model.checkFile(file) } }
                .disabled(model.checking.contains(key) || model.uploading.contains(key))
            if case .found(let report)? = model.outcomes[key], let link = report.link {
                Button("Open in VirusTotal") { NSWorkspace.shared.open(link) }
            }
            if model.outcomes[key] == .unknown {
                Button("Upload to VirusTotal…", action: onUpload)
            }
        } else {
            Button("Add a VirusTotal Key…") {
                settingsTab = .security
                openSettings()
            }
        }
    }
}

extension View {
    /// Asks before a file is sent to VirusTotal, which keeps it and shares it.
    func virusTotalUploadDialog(_ file: Binding<URL?>, model: VirusTotalModel) -> some View {
        confirmationDialog(
            file.wrappedValue.map { String(localized: "Upload \($0.lastPathComponent) to VirusTotal?") } ?? "",
            isPresented: Binding(get: { file.wrappedValue != nil }, set: { if !$0 { file.wrappedValue = nil } }),
            presenting: file.wrappedValue
        ) { url in
            Button("Upload") { Task { _ = await model.upload(url) } }
        } message: { _ in
            Text("VirusTotal keeps the file and shares it with security companies and its paying customers, who can download it. Don't send anything with private details in it. Sammy sends it without its name.")
        }
    }
}
