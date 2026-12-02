import AppKit
import SwiftUI

/// One thing iCloud can sync, and what it sends to Apple when it's on.
nonisolated enum ICloudService: String, CaseIterable, Identifiable, Sendable {
    case drive, photos, passwords, messages, mail, contacts, calendars, reminders, notes, safari, findMy, home, freeform, siri

    var id: String { rawValue }

    var title: String {
        switch self {
        case .drive: String(localized: "iCloud Drive")
        case .photos: String(localized: "Photos")
        case .passwords: String(localized: "Passwords & Keychain")
        case .messages: String(localized: "Messages in iCloud")
        case .mail: String(localized: "iCloud Mail")
        case .contacts: String(localized: "Contacts")
        case .calendars: String(localized: "Calendars")
        case .reminders: String(localized: "Reminders")
        case .notes: String(localized: "Notes")
        case .safari: String(localized: "Safari")
        case .findMy: String(localized: "Find My Mac")
        case .home: String(localized: "Home")
        case .freeform: String(localized: "Freeform")
        case .siri: String(localized: "Siri")
        }
    }

    var symbol: String {
        switch self {
        case .drive: "icloud"
        case .photos: "photo.on.rectangle"
        case .passwords: "key"
        case .messages: "message"
        case .mail: "envelope"
        case .contacts: "person.crop.circle"
        case .calendars: "calendar"
        case .reminders: "checklist"
        case .notes: "note.text"
        case .safari: "safari"
        case .findMy: "location"
        case .home: "house"
        case .freeform: "scribble"
        case .siri: "waveform"
        }
    }

    /// What goes to iCloud, and whether Apple can read it without Advanced Data Protection.
    var detail: String {
        switch self {
        case .drive: String(localized: "Desktop and Documents too, if that's on, and the folders apps keep in iCloud.")
        case .photos: String(localized: "Every photo and video, with places and faces, unless Advanced Data Protection is on.")
        case .passwords: String(localized: "Passwords, passkeys, and Wi-Fi passwords. Always end-to-end encrypted.")
        case .messages: String(localized: "Your message history. End-to-end encrypted, though its key is in iCloud Backup unless Advanced Data Protection is on.")
        case .mail: String(localized: "Your iCloud address's email. Mail isn't end-to-end encrypted.")
        case .contacts: String(localized: "Everyone in Contacts, with their details.")
        case .calendars: String(localized: "Events and invitations. Calendars aren't end-to-end encrypted.")
        case .reminders: String(localized: "Lists and reminders, with any places attached.")
        case .notes: String(localized: "Notes and their attachments. Locked notes stay encrypted.")
        case .safari: String(localized: "Bookmarks, Reading List, and open tabs. History is end-to-end encrypted.")
        case .findMy: String(localized: "Where this Mac is, so it can be found, locked, or erased.")
        case .home: String(localized: "Your home's accessories and rooms. End-to-end encrypted.")
        case .freeform: String(localized: "Boards and what's on them.")
        case .siri: String(localized: "What Siri learns about how you use it. End-to-end encrypted.")
        }
    }

    /// System Settings › your name › iCloud, where each of these is turned on or off.
    static let settings = URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings:icloud")!
}

/// Privacy › iCloud Syncing: what each iCloud service sends to Apple, and the way to the page in
/// System Settings that turns them on or off. macOS doesn't let apps read which are on.
struct ICloudServicesView: View {
    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Button("Open iCloud Settings") { NSWorkspace.shared.open(ICloudService.settings) }
                        .buttonStyle(.glass)
                } label: {
                    Text("Turn services on or off")
                    Text("macOS doesn't let apps see which are on, so Sammy shows what each sends and opens the page where you choose.")
                }
            }
            Section {
                ForEach(ICloudService.allCases) { service in
                    Label {
                        Text(service.title)
                        Text(service.detail)
                    } icon: {
                        Image(systemName: service.symbol)
                            .foregroundStyle(.tint)
                            .frame(width: 20)
                    }
                }
            } header: {
                Text("What Each Sends to iCloud")
            } footer: {
                Text("With Advanced Data Protection on, most of these are end-to-end encrypted and Apple can't read them. Mail, Contacts, and Calendars never are. It's under Advanced Data Protection on the same page.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
