import Foundation

/// A privacy permission an app needs macOS's approval for, by the name macOS's permission
/// database (TCC) gives it. Location and Local Network are kept elsewhere and aren't here.
nonisolated enum Permission: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case fullDiskAccess = "kTCCServiceSystemPolicyAllFiles"
    case accessibility = "kTCCServiceAccessibility"
    case screenRecording = "kTCCServiceScreenCapture"
    case inputMonitoring = "kTCCServiceListenEvent"
    case camera = "kTCCServiceCamera"
    case microphone = "kTCCServiceMicrophone"
    case automation = "kTCCServiceAppleEvents"
    case appManagement = "kTCCServiceSystemPolicyAppBundles"
    case developerTools = "kTCCServiceDeveloperTool"
    case desktopFolder = "kTCCServiceSystemPolicyDesktopFolder"
    case documentsFolder = "kTCCServiceSystemPolicyDocumentsFolder"
    case downloadsFolder = "kTCCServiceSystemPolicyDownloadsFolder"
    case networkVolumes = "kTCCServiceSystemPolicyNetworkVolumes"
    case removableVolumes = "kTCCServiceSystemPolicyRemovableVolumes"
    case contacts = "kTCCServiceAddressBook"
    case calendars = "kTCCServiceCalendar"
    case reminders = "kTCCServiceReminders"
    case photos = "kTCCServicePhotos"
    case bluetooth = "kTCCServiceBluetoothAlways"
    case speechRecognition = "kTCCServiceSpeechRecognition"
    case mediaLibrary = "kTCCServiceMediaLibrary"

    var id: Self { self }

    /// The name `tccutil` takes: "Camera", "ScreenCapture", "SystemPolicyAllFiles".
    var serviceName: String { String(rawValue.dropFirst("kTCCService".count)) }

    /// The part of Privacy & Security settings that lists it.
    var settingsURL: URL? {
        let anchor = switch self {
        case .fullDiskAccess: "Privacy_AllFiles"
        case .accessibility: "Privacy_Accessibility"
        case .screenRecording: "Privacy_ScreenCapture"
        case .inputMonitoring: "Privacy_ListenEvent"
        case .camera: "Privacy_Camera"
        case .microphone: "Privacy_Microphone"
        case .automation: "Privacy_Automation"
        case .appManagement: "Privacy_AppBundles"
        case .developerTools: "Privacy_DevTools"
        case .desktopFolder, .documentsFolder, .downloadsFolder, .networkVolumes, .removableVolumes: "Privacy_FilesAndFolders"
        case .contacts: "Privacy_Contacts"
        case .calendars: "Privacy_Calendars"
        case .reminders: "Privacy_Reminders"
        case .photos: "Privacy_Photos"
        case .bluetooth: "Privacy_Bluetooth"
        case .speechRecognition: "Privacy_SpeechRecognition"
        case .mediaLibrary: "Privacy_Media"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
    }
}

/// One app's answer for one permission, as the permission database keeps it.
nonisolated struct PermissionGrant: Identifiable, Hashable, Sendable {
    let permission: Permission
    /// A bundle ID, or a program's path for tools that aren't apps.
    let client: String
    let isPath: Bool
    let isAllowed: Bool
    /// Allowed only in part, like some photos rather than all.
    let isLimited: Bool
    /// When the answer was last changed.
    let changed: Date?
    /// For Automation, the app it may control.
    let target: String?

    var id: String { "\(permission.rawValue) \(client) \(target ?? "")" }

    /// tccutil resets by bundle ID, so a program known only by its path can't be reset here.
    var canReset: Bool { !isPath && AdminCommand.isBundleID(client) }
}
