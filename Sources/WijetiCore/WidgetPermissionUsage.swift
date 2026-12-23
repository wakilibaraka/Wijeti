import Foundation

/// One installed widget, reduced to what the permission list needs to answer
/// "which widgets use this permission?".
public struct WidgetPermissionCandidate: Equatable, Sendable {
    public var id: String
    public var title: String
    /// Set when a bundled/native widget has an explicit renderer.
    public var nativeKind: NativeWidgetKind?
    /// Source text for imported widgets, scanned for known permission APIs.
    public var source: String?

    public init(
        id: String,
        title: String,
        nativeKind: NativeWidgetKind? = nil,
        source: String? = nil
    ) {
        self.id = id
        self.title = title
        self.nativeKind = nativeKind
        self.source = source
    }
}

/// Maps installed widgets to the permission ids they are known to need.
///
/// Native widgets use an explicit table. Imported widgets are scripts with no manifest field
/// for permissions, so their source is scanned for the framework calls and app-script tokens
/// that require a grant. The rules stay conservative: a false match only adds a name to a
/// "Used by" line, but an obviously wrong suggestion is still worth avoiding.
public enum WidgetPermissionUsage {
    public static func usedBy(_ widgets: [WidgetPermissionCandidate]) -> [String: [String]] {
        var result: [String: Set<String>] = [:]
        for widget in widgets {
            let title = widget.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            for permissionID in permissionIDs(for: widget) {
                result[permissionID, default: []].insert(title)
            }
        }
        return result.mapValues { names in
            names.sorted { lhs, rhs in
                lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
            }
        }
    }

    public static func permissionIDs(for widget: WidgetPermissionCandidate) -> Set<String> {
        var ids: Set<String> = []
        if let kind = widget.nativeKind {
            ids.formUnion(nativePermissions(for: kind))
        }
        if let source = widget.source, !source.isEmpty {
            ids.formUnion(sourcePermissions(in: source))
        }
        return ids
    }

    static func nativePermissions(for kind: NativeWidgetKind) -> Set<String> {
        switch kind {
        case .weather:
            return ["location"]
        case .calendar:
            return ["calendars"]
        case .photo:
            return ["filesFolders"]
        case .nowPlaying, .lyrics:
            // These use the MediaRemote feed, not AppleScript Automation.
            return []
        default:
            return []
        }
    }

    private static let sourceRules: [(id: String, tokens: [String])] = [
        ("calendars", ["EKEventStore", "EventKit", "NSCalendars", "calendarsUsage", "icalBuddy"]),
        ("reminders", ["requestFullAccessToReminders", "EKEntityType.reminder", "NSReminders"]),
        ("contacts", ["CNContactStore", "Contacts.framework", "NSContactsUsageDescription"]),
        ("photos", ["PHPhotoLibrary", "Photos.framework", "PhotosUI", "NSPhotoLibraryUsageDescription"]),
        ("camera", ["AVCaptureDevice", "getUserMedia", "NSCameraUsageDescription"]),
        ("microphone", ["AVAudioRecorder", "AVAudioEngine", "NSMicrophoneUsageDescription"]),
        ("location", ["CLLocationManager", "CoreLocation", "navigator.geolocation", "NSLocationWhenInUse"]),
        ("bluetooth", ["CBCentralManager", "CoreBluetooth", "NSBluetoothAlways"]),
        ("media", ["MPMediaLibrary", "MPMusicPlayerController", "NSAppleMusicUsageDescription"]),
        ("speech", ["SFSpeechRecognizer", "Speech.framework", "NSSpeechRecognitionUsageDescription"]),
        ("localNetwork", ["NWBrowser", "NetService", "NSNetService", "NSLocalNetworkUsageDescription"]),
        ("filesFolders", [
            "NSDesktopFolderUsageDescription", "NSDocumentsFolderUsageDescription",
            "NSDownloadsFolderUsageDescription", "/Desktop/", "/Documents/", "/Downloads/",
        ]),
        ("fullDisk", ["TCC.db", "/Library/Mail", "/Library/Messages", "/Library/Safari"]),
        ("accessibility", ["AXUIElement", "AXIsProcessTrusted", "AXError"]),
        ("screenRecording", [
            "CGDisplayStream", "CGWindowListCreateImage", "ScreenCaptureKit",
            "CGPreflightScreenCaptureAccess",
        ]),
        ("inputMonitoring", [
            "CGEventTapCreate", "CGPreflightListenEventAccess", "addGlobalMonitorForEvents",
        ]),
        ("notifications", ["UNUserNotificationCenter"]),
        ("automation.com.apple.Music", [
            "com.apple.Music", "tell application \"Music\"", "Application(\"Music\")",
        ]),
        ("automation.com.spotify.client", [
            "com.spotify.client", "tell application \"Spotify\"", "Application(\"Spotify\")",
        ]),
        ("automation.com.apple.systemevents", [
            "com.apple.systemevents", "System Events",
        ]),
        ("automation.com.apple.finder", [
            "com.apple.finder", "tell application \"Finder\"", "Application(\"Finder\")",
        ]),
        ("automation.com.apple.Safari", [
            "com.apple.Safari", "tell application \"Safari\"", "Application(\"Safari\")",
        ]),
        ("automation.com.apple.iCal", [
            "com.apple.iCal", "tell application \"Calendar\"", "Application(\"Calendar\")",
        ]),
        ("automation.com.apple.reminders", [
            "com.apple.reminders", "tell application \"Reminders\"", "Application(\"Reminders\")",
        ]),
        ("automation.com.apple.mail", [
            "com.apple.mail", "tell application \"Mail\"", "Application(\"Mail\")", "Mail.app",
        ]),
    ]

    static func sourcePermissions(in source: String) -> Set<String> {
        var ids: Set<String> = []
        for rule in sourceRules {
            if rule.tokens.contains(where: { source.localizedCaseInsensitiveContains($0) }) {
                ids.insert(rule.id)
            }
        }
        return ids
    }
}
