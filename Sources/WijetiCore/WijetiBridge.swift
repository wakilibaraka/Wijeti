import Foundation

// MARK: - KatiKati × Wijeti bridge, contract v1
//
// Two single-writer files in ~/Library/Application Support/KatiKatiWijetiBridge/:
//   katikati-state.json  written ONLY by KatiKati, read by Wijeti
//   wijeti-state.json    written ONLY by Wijeti, read by KatiKati
// Two files, not one, because an atomic rename still loses an update when two writers
// merge different keys into the same file.
//
// This file is canonical in Wijeti. KatiKati keeps a verbatim copy at
// Vendor/WijetiBridge/WijetiBridge.swift; `shasum -a 256` on both must match.
//
// Foundation only, no AppKit: the peer liveness check is injected, so `WijetiCore` stays
// platform-free and tests decide alive / dead / recycled-pid deterministically. A host
// supplies the real probe as
//   NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == expected

public enum BridgeContract {
    public static let schemaVersion = 1
    public static let directoryName = "KatiKatiWijetiBridge"
    public static let katiKatiStateFile = "katikati-state.json"
    public static let wijetiStateFile = "wijeti-state.json"
    public static let katiKatiBundleID = "com.katikati.app"
    public static let wijetiBundleID = "com.wijeti.Wijeti"
    public static let katiKatiChanged = Notification.Name("com.katikati.bridge.changed")
    public static let wijetiChanged = Notification.Name("com.wijeti.bridge.changed")

    /// Informational only: how long ago a peer rewrote its file. A healthy idle app does not
    /// rewrite state, so this never decides liveness.
    public static let freshnessWindow: TimeInterval = 120
}

/// The four surfaces Wijeti can take over. `delegatedSurfaces` and `claimedSurfaces`
/// carry the same case, so one raw value means one thing on both sides.
public enum BridgeSurface: String, Codable, CaseIterable, Sendable {
    case wallpaper
    case desktopWidgets
    case lockScreen
    case displayAppearance
}

public struct BridgePaths: Equatable, Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public static func standard(home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> BridgePaths {
        BridgePaths(
            directory: home
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
                .appendingPathComponent(BridgeContract.directoryName, isDirectory: true)
        )
    }

    public var katiKatiState: URL { directory.appendingPathComponent(BridgeContract.katiKatiStateFile) }
    public var wijetiState: URL { directory.appendingPathComponent(BridgeContract.wijetiStateFile) }
}

// MARK: - Peer liveness

public enum BridgePeerStatus: String, Codable, Equatable, Sendable {
    case notInstalled
    case stopped
    case running
}

public struct BridgePeer: Codable, Equatable, Sendable {
    public var pid: Int32
    public var bundleIdentifier: String
    public var updatedAt: TimeInterval

    public init(pid: Int32, bundleIdentifier: String, updatedAt: TimeInterval) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.updatedAt = updatedAt
    }

    /// A stored pid is only a hint, never a state. `isAlive` must confirm the pid still belongs
    /// to `expectedBundleID`; a pid recycled by another process therefore reads `.stopped`.
    public static func status(
        of peer: BridgePeer?,
        expectedBundleID: String,
        isAlive: (Int32, String) -> Bool
    ) -> BridgePeerStatus {
        guard let peer else { return .notInstalled }
        guard peer.pid > 0, peer.bundleIdentifier == expectedBundleID else { return .stopped }
        return isAlive(peer.pid, peer.bundleIdentifier) ? .running : .stopped
    }
}

// MARK: - Shared data (one block, redacted once by the writer)

public enum LockScreenDetail: String, Codable, CaseIterable, Sendable {
    /// Matches KatiKati's `LockScreenDetailMode.busyOnly` raw value, so the mapping is free.
    case busyOnly
    case titles
}

public struct WeatherSnapshot: Codable, Equatable, Sendable {
    public var temperatureCelsius: Double?
    public var symbol: String?
    public var condition: String?
    public var place: String?
    public var units: String?

    public init(temperatureCelsius: Double? = nil, symbol: String? = nil, condition: String? = nil,
                place: String? = nil, units: String? = nil) {
        self.temperatureCelsius = temperatureCelsius
        self.symbol = symbol
        self.condition = condition
        self.place = place
        self.units = units
    }
}

public struct NowPlayingSnapshot: Codable, Equatable, Sendable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var isPlaying: Bool
    public var artworkPath: String?
    public var elapsed: Double?
    public var duration: Double?

    public init(title: String? = nil, artist: String? = nil, album: String? = nil, isPlaying: Bool = false,
                artworkPath: String? = nil, elapsed: Double? = nil, duration: Double? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.artworkPath = artworkPath
        self.elapsed = elapsed
        self.duration = duration
    }
}

public struct CalendarEventSnapshot: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var start: TimeInterval
    public var end: TimeInterval
    public var isAllDay: Bool
    public var colorRGB: [Double]

    public init(id: String, title: String, start: TimeInterval, end: TimeInterval,
                isAllDay: Bool = false, colorRGB: [Double] = []) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.colorRGB = colorRGB
    }
}

public struct SharedData: Codable, Equatable, Sendable {
    public var weather: WeatherSnapshot?
    public var nowPlaying: NowPlayingSnapshot?
    public var calendarEvents: [CalendarEventSnapshot]

    public init(weather: WeatherSnapshot? = nil, nowPlaying: NowPlayingSnapshot? = nil,
                calendarEvents: [CalendarEventSnapshot] = []) {
        self.weather = weather
        self.nowPlaying = nowPlaying
        self.calendarEvents = calendarEvents
    }

    /// Redaction happens in the writer, before the file lands, so a lock-surface widget cannot
    /// read a title the user asked to hide. Weather and times survive; names do not.
    public func redacted(for detail: LockScreenDetail, busyPlaceholder: String = "Busy") -> SharedData {
        guard detail == .busyOnly else { return self }
        var copy = self
        copy.calendarEvents = calendarEvents.map { event in
            var redacted = event
            redacted.title = busyPlaceholder
            return redacted
        }
        if var playing = copy.nowPlaying {
            playing.title = nil
            playing.artist = nil
            playing.album = nil
            copy.nowPlaying = playing
        }
        return copy
    }
}

public struct LockScreenState: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var detail: LockScreenDetail

    public init(enabled: Bool = false, detail: LockScreenDetail = .busyOnly) {
        self.enabled = enabled
        self.detail = detail
    }
}

// MARK: - Two-phase wallpaper handoff

public enum WallpaperHandoffPhase: String, Codable, Equatable, Sendable {
    case idle
    case releasing
    case released
    case ownedByWijeti
    case reclaiming
}

public struct WallpaperHandoff: Codable, Equatable, Sendable {
    public var phase: WallpaperHandoffPhase
    /// The user's own wallpapers, captured per display by KatiKati before it stops painting.
    /// Wijeti adopts these verbatim and must never capture the desktop again — capturing while
    /// KatiKati is mid-restore would persist a KatiKati-painted frame as the user's original.
    public var originalURLsByDisplayUUID: [String: String]
    public var changedAt: TimeInterval

    public init(phase: WallpaperHandoffPhase = .idle, originalURLsByDisplayUUID: [String: String] = [:],
                changedAt: TimeInterval = 0) {
        self.phase = phase
        self.originalURLsByDisplayUUID = originalURLsByDisplayUUID
        self.changedAt = changedAt
    }

    private enum CodingKeys: String, CodingKey {
        case phase, originalURLsByDisplayUUID, changedAt
    }

    /// An unknown phase from a newer build reads as `.idle`: neither app then assumes a handoff
    /// it cannot interpret.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decodeIfPresent(String.self, forKey: .phase) ?? ""
        phase = WallpaperHandoffPhase(rawValue: raw) ?? .idle
        originalURLsByDisplayUUID = try container.decodeIfPresent([String: String].self,
                                                                 forKey: .originalURLsByDisplayUUID) ?? [:]
        changedAt = try container.decodeIfPresent(TimeInterval.self, forKey: .changedAt) ?? 0
    }
}

// MARK: - The two state files

public struct KatiKatiBridgeState: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var peer: BridgePeer
    public var delegatedSurfaces: [BridgeSurface]
    public var wallpaperHandoff: WallpaperHandoff
    /// One block for weather, media and calendar. Ambient, not lock-screen-specific; the writer
    /// stores it already redacted per `lockScreen.detail`.
    public var sharedData: SharedData
    public var lockScreen: LockScreenState

    public init(schemaVersion: Int = BridgeContract.schemaVersion, peer: BridgePeer,
                delegatedSurfaces: [BridgeSurface] = [], wallpaperHandoff: WallpaperHandoff = WallpaperHandoff(),
                sharedData: SharedData = SharedData(), lockScreen: LockScreenState = LockScreenState()) {
        self.schemaVersion = schemaVersion
        self.peer = peer
        self.delegatedSurfaces = delegatedSurfaces
        self.wallpaperHandoff = wallpaperHandoff
        self.sharedData = sharedData
        self.lockScreen = lockScreen
    }

    public func delegates(_ surface: BridgeSurface) -> Bool { delegatedSurfaces.contains(surface) }
}

public struct WidgetSlot: Codable, Equatable, Sendable {
    public var slot: Int?
    public var x: Double?
    public var y: Double?
    public var width: Double?
    public var height: Double?

    public init(slot: Int? = nil, x: Double? = nil, y: Double? = nil, width: Double? = nil, height: Double? = nil) {
        self.slot = slot
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct WidgetPublication: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var hidden: Bool
    public var screens: [Int]
    public var inBackground: Bool
    public var frame: WidgetSlot?

    public init(id: String, title: String = "", hidden: Bool = false, screens: [Int] = [],
                inBackground: Bool = false, frame: WidgetSlot? = nil) {
        self.id = id
        self.title = title
        self.hidden = hidden
        self.screens = screens
        self.inBackground = inBackground
        self.frame = frame
    }
}

public struct WallpaperPublication: Codable, Equatable, Sendable {
    public var mode: String
    public var owner: String?
    public var accentHexes: [String]
    public var paintedAt: TimeInterval?
    public var paintedFile: String?

    public init(mode: String = "off", owner: String? = nil, accentHexes: [String] = [],
                paintedAt: TimeInterval? = nil, paintedFile: String? = nil) {
        self.mode = mode
        self.owner = owner
        self.accentHexes = accentHexes
        self.paintedAt = paintedAt
        self.paintedFile = paintedFile
    }
}

public struct WijetiBridgeState: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var peer: BridgePeer
    public var claimedSurfaces: [BridgeSurface]
    public var wallpaper: WallpaperPublication
    public var widgets: [WidgetPublication]
    public var lockScreenTokens: [String: String]

    public init(schemaVersion: Int = BridgeContract.schemaVersion, peer: BridgePeer,
                claimedSurfaces: [BridgeSurface] = [], wallpaper: WallpaperPublication = WallpaperPublication(),
                widgets: [WidgetPublication] = [], lockScreenTokens: [String: String] = [:]) {
        self.schemaVersion = schemaVersion
        self.peer = peer
        self.claimedSurfaces = claimedSurfaces
        self.wallpaper = wallpaper
        self.widgets = widgets
        self.lockScreenTokens = lockScreenTokens
    }

    public func claims(_ surface: BridgeSurface) -> Bool { claimedSurfaces.contains(surface) }
}

// MARK: - Who paints what

public enum BridgeOwner: String, Codable, Equatable, Sendable {
    case katiKati
    case wijeti
    /// Both sides believe they own the surface. A bug signal: the shell keeps painting so the
    /// desktop is never blank, and the condition is logged.
    case conflict
}

public enum BridgeArbitration {
    /// Wijeti owns a surface only when KatiKati delegated it, Wijeti claimed it, and Wijeti is
    /// running. A quit or crashed Wijeti falls back to KatiKati, so no surface is ever ownerless.
    public static func owner(
        of surface: BridgeSurface,
        katiKati: KatiKatiBridgeState?,
        wijeti: WijetiBridgeState?,
        wijetiRunning: Bool
    ) -> BridgeOwner {
        let delegated = katiKati?.delegates(surface) ?? false
        let claimed = wijeti?.claims(surface) ?? false
        switch (delegated, claimed) {
        case (true, true): return wijetiRunning ? .wijeti : .katiKati
        case (true, false): return .katiKati
        case (false, true): return .conflict
        case (false, false): return .katiKati
        }
    }
}

// MARK: - wijeti:// actions

public enum WijetiAction: Equatable, Sendable {
    case library(category: String?)
    case addWidget(id: String)
    case wallpaperFolder(path: String?)
}

public enum WijetiURLRouter {
    public static let scheme = "wijeti"

    public static func url(for action: WijetiAction) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        switch action {
        case .library(let category):
            components.host = "library"
            if let category, !category.isEmpty {
                components.queryItems = [URLQueryItem(name: "category", value: category)]
            }
        case .addWidget(let id):
            components.host = "add-widget"
            components.queryItems = [URLQueryItem(name: "id", value: id)]
        case .wallpaperFolder(let path):
            components.host = "wallpaper"
            if let path, !path.isEmpty {
                components.queryItems = [URLQueryItem(name: "path", value: path)]
            }
        }
        // `URL` cannot be force-unwrapped here: the pieces are constants plus escaped query values.
        return components.url ?? URL(string: "\(scheme)://library")!
    }

    public static func action(from url: URL) -> WijetiAction? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let destination = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        func query(_ name: String) -> String? {
            components?.queryItems?.first { $0.name == name }?.value
        }
        switch destination {
        case "library": return .library(category: query("category"))
        case "add-widget": return query("id").map { WijetiAction.addWidget(id: $0) }
        case "wallpaper": return .wallpaperFolder(path: query("path"))
        default: return nil
        }
    }
}

// MARK: - File I/O

public struct BridgeFile: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    public func read<T: Decodable>(_ type: T.Type) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// Writes atomically and keeps keys this build does not know about, so a newer peer's fields
    /// survive a round trip. One writer per file means the merge only ever sees its own history.
    public func write<T: Encodable>(_ value: T) throws {
        let encoded = try Self.encoder().encode(value)
        let fresh = (try? JSONSerialization.jsonObject(with: encoded)) as? [String: Any] ?? [:]
        let existing = (try? Data(contentsOf: url))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        var merged = existing
        for (key, value) in fresh { merged[key] = value }
        let data = try JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys])
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func remove() throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }
}
