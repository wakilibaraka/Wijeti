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

    /// A running app rewrites its peer timestamp on this cadence even when nothing else changes.
    public static let heartbeatInterval: TimeInterval = 5

    /// A snapshot older than this is stale even when the peer pid still exists (for example a
    /// hung process). Stale snapshots are ignored instead of driving layout, lock or accent state.
    public static let staleAfter: TimeInterval = 20

    /// Kept for source compatibility with the earlier informational check.
    public static let freshnessWindow: TimeInterval = staleAfter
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

    /// What the companion UI shows: live and fresh, running but stale, or absent/stopped.
    /// The process check comes first so a crashed app is `.off` immediately; freshness then
    /// catches a process that is still alive but has stopped publishing.
    public static func connectionState(
        of peer: BridgePeer?,
        expectedBundleID: String,
        isAlive: (Int32, String) -> Bool,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> BridgeConnectionState {
        guard let peer, status(of: peer, expectedBundleID: expectedBundleID, isAlive: isAlive) == .running
        else { return .off }
        return BridgeFreshness.isFresh(peer, now: now) ? .connected : .degraded
    }
}

public enum BridgeConnectionState: String, Codable, Equatable, Sendable {
    case connected
    case degraded
    case off
}

/// Freshness is about snapshot age, independent of pid liveness. A healthy app rewrites its peer
/// timestamp on the heartbeat interval even when no other field changes.
public enum BridgeFreshness {
    public static func isFresh(
        _ peer: BridgePeer?,
        now: TimeInterval = Date().timeIntervalSince1970,
        window: TimeInterval = BridgeContract.staleAfter
    ) -> Bool {
        guard let peer, peer.updatedAt > 0 else { return false }
        let age = now - peer.updatedAt
        return age >= -window && age <= window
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

/// The weather city and units the user picked in KatiKati, so Wijeti can fetch the same place
/// natively when KatiKati is closed.
public struct WeatherPreferenceSync: Codable, Equatable, Sendable {
    public var cityName: String?
    public var latitude: Double?
    public var longitude: Double?
    public var temperatureUnit: String?
    public var windUnit: String?
    /// Set only when a user edit in Wijeti should flow back to KatiKati. KatiKati ignores
    /// snapshots without it and remembers the last applied edit to avoid echo loops.
    public var editedAt: TimeInterval?

    public init(cityName: String? = nil, latitude: Double? = nil, longitude: Double? = nil,
                temperatureUnit: String? = nil, windUnit: String? = nil,
                editedAt: TimeInterval? = nil) {
        self.cityName = cityName
        self.latitude = latitude
        self.longitude = longitude
        self.temperatureUnit = temperatureUnit
        self.windUnit = windUnit
        self.editedAt = editedAt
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
    /// read a calendar title the user asked to hide. Weather and times always survive.
    ///
    /// Busy-only is the calendar switch — the settings row calls it "Event detail" — so it hides
    /// event names and nothing else. Music titles and artists pass through: the system's own lock
    /// screen shows what is playing, and redacting it here left the lock music card with no track
    /// to draw, which read as "music never appears on the lock screen".
    public func redacted(for detail: LockScreenDetail, busyPlaceholder: String = "Busy") -> SharedData {
        guard detail == .busyOnly else { return self }
        var copy = self
        copy.calendarEvents = calendarEvents.map { event in
            var redacted = event
            redacted.title = busyPlaceholder
            return redacted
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

// MARK: - Dock geometry & widget placement (the one rule both apps run)

/// A rectangle in Cocoa screen points (bottom-left origin, global display space).
///
/// Plain numbers instead of `CGRect` so this file stays Foundation-only and stays byte-identical
/// with KatiKati's vendored copy; each app converts at its own boundary.
public struct BridgeRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var isEmpty: Bool { width <= 0 || height <= 0 }

    public func intersects(_ other: BridgeRect) -> Bool {
        minX < other.maxX && other.minX < maxX && minY < other.maxY && other.minY < maxY
    }
}

/// Where KatiKati's own dock sits, per display, so Wijeti can keep widgets out from behind it.
///
/// The system Dock already shrinks `NSScreen.visibleFrame`; Dock II is a floating panel, so
/// nothing tells the WindowServer about it. KatiKati therefore publishes the band and both apps
/// trim it with the same rule below.
public struct DockBand: Codable, Equatable, Sendable {
    public var displayUUID: String
    public var rect: BridgeRect
    /// The screen edge the dock hugs: `bottom`, `left`, `right` or `top`.
    public var edge: String
    /// A dock that hides itself reserves nothing: while it is away the whole desktop is usable.
    public var autoHide: Bool
    public var updatedAt: TimeInterval

    public init(displayUUID: String, rect: BridgeRect, edge: String = "bottom",
                autoHide: Bool = false, updatedAt: TimeInterval = 0) {
        self.displayUUID = displayUUID
        self.rect = rect
        self.edge = edge
        self.autoHide = autoHide
        self.updatedAt = updatedAt
    }
}

/// Which KatiKati surface a clearance rectangle describes. Dock keeps its own `dockBands`
/// list; this covers the other floating surfaces Wijeti must keep its widgets clear of.
public enum ClearanceSurface: String, Codable, CaseIterable, Sendable {
    /// The SideDeck panel while it is open.
    case sideDeck
    /// An edge bar (notes deck) pill or fan while it is shown.
    case edgeBar
    /// One visible Finder-backed desktop folder box (an obstacle, not an edge strip).
    case desktopBox
}

/// A floating KatiKati panel that Wijeti widgets must not sit behind, in Cocoa screen points.
/// Side deck and edge bar bands hug a screen edge (`edge` tells which); desktop boxes are
/// free-floating rectangles and never trim an edge.
public struct ClearanceBand: Codable, Equatable, Sendable {
    public var displayUUID: String
    public var surface: ClearanceSurface
    public var rect: BridgeRect
    public var edge: String
    public var autoHide: Bool
    /// Stable id for a desktop box, so a redraw can replace one box without moving the others.
    public var identifier: String?
    public var updatedAt: TimeInterval

    public init(displayUUID: String, surface: ClearanceSurface, rect: BridgeRect,
                edge: String = "bottom", autoHide: Bool = false, identifier: String? = nil,
                updatedAt: TimeInterval = 0) {
        self.displayUUID = displayUUID
        self.surface = surface
        self.rect = rect
        self.edge = edge
        self.autoHide = autoHide
        self.identifier = identifier
        self.updatedAt = updatedAt
    }
}

/// Whether desktop widgets keep clear of the KatiKati dock.
///
/// `keepClear` is the default and the safe choice. `allowUnderDock` is the user forcing widgets
/// to be allowed behind the dock — all-or-nothing, with a warning toast, because a partial
/// allowance has no visible effect at either app's card sizes.
public enum DockClearance: String, Codable, CaseIterable, Sendable {
    case keepClear
    case allowUnderDock
}

/// Whether desktop widgets may overlap each other. `spread` is the layout every widget starts in;
/// `stack` is the user deliberately stacking them, and is warned about in both apps.
public enum WidgetOverlap: String, Codable, CaseIterable, Sendable {
    case spread
    case stack
}

/// The placement rule both apps run: where the usable desktop is, and what counts as covered.
public enum WidgetPlacementRules {
    /// Breathing room between a widget and the dock's visible edge.
    public static let defaultGap: Double = 8

    /// The screen edge a band hugs: the edge nearest the band's *centre*, which is unambiguous
    /// for a tall side dock as well as a wide bottom one. (Comparing each side of the band to
    /// each edge ties on a band that shares a corner with the screen, and a tie wrongly turned a
    /// 60 pt side dock into a bottom dock that ate the whole desktop.)
    public static func edge(for band: BridgeRect, on screen: BridgeRect) -> String {
        let centreX = band.minX + band.width / 2
        let centreY = band.minY + band.height / 2
        let candidates: [(edge: String, distance: Double)] = [
            ("bottom", centreY - screen.minY),
            ("left", centreX - screen.minX),
            ("right", screen.maxX - centreX),
            ("top", screen.maxY - centreY),
        ]
        return candidates.min { $0.distance < $1.distance }?.edge ?? "bottom"
    }

    /// `area` trimmed clear of every published dock band, or unchanged when the user forced
    /// widgets under the dock. Auto-hiding bands and bands on another display never trim.
    public static func clearingDock(
        _ area: BridgeRect,
        screen: BridgeRect,
        bands: [DockBand],
        clearance: DockClearance,
        gap: Double = defaultGap
    ) -> BridgeRect {
        guard clearance == .keepClear else { return area }
        var result = area
        for band in bands where !band.autoHide && !band.rect.isEmpty && band.rect.intersects(screen) {
            let pad = max(0, gap)
            switch edge(for: band.rect, on: screen) {
            case "left":
                let newMinX = max(result.minX, band.rect.maxX + pad)
                let width = max(0, result.maxX - min(result.maxX, newMinX))
                result = BridgeRect(x: min(result.maxX, newMinX), y: result.y,
                                    width: width, height: result.height)
            case "right":
                let newMaxX = min(result.maxX, band.rect.minX - pad)
                let width = max(0, max(result.minX, newMaxX) - result.minX)
                result = BridgeRect(x: result.x, y: result.y, width: width, height: result.height)
            case "top":
                let newMaxY = min(result.maxY, band.rect.minY - pad)
                let height = max(0, max(result.minY, newMaxY) - result.minY)
                result = BridgeRect(x: result.x, y: result.y, width: result.width, height: height)
            default:
                let newMinY = max(result.minY, band.rect.maxY + pad)
                let height = max(0, result.maxY - min(result.maxY, newMinY))
                result = BridgeRect(x: result.x, y: min(result.maxY, newMinY),
                                    width: result.width, height: height)
            }
        }
        return result
    }

    /// True when `frame` lands inside a visible dock band — what the warning copy reports.
    public static func isCovered(_ frame: BridgeRect, by bands: [DockBand], on screen: BridgeRect) -> Bool {
        bands.contains { band in
            !band.autoHide && band.rect.intersects(screen) && band.rect.intersects(frame)
        }
    }
}

/// Each app publishes the placement policy it is running, so the peer can show or log it.
/// Where Wijeti may place widgets on one display, in Cocoa screen points.
///
/// Published so KatiKati can align its own desktop boxes with the same rectangle instead of
/// inventing a second, subtly different safe area.
public struct SafeAreaPublication: Codable, Equatable, Sendable {
    public var displayUUID: String
    public var rect: BridgeRect

    public init(displayUUID: String, rect: BridgeRect) {
        self.displayUUID = displayUUID
        self.rect = rect
    }
}

public struct WidgetLayoutPublication: Codable, Equatable, Sendable {
    public var dockClearance: String
    public var overlap: String

    public init(dockClearance: String = DockClearance.keepClear.rawValue,
                overlap: String = WidgetOverlap.spread.rawValue) {
        self.dockClearance = dockClearance
        self.overlap = overlap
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
    /// Where Dock II is on each display, so Wijeti can keep widgets out from behind it.
    public var dockBands: [DockBand]
    /// SideDeck, edge bar and desktop folder box rects, so Wijeti keeps widgets clear of them.
    public var clearanceBands: [ClearanceBand]
    /// The city and units KatiKati is showing, so Wijeti fetches the same weather itself.
    public var weatherPreferences: WeatherPreferenceSync?
    /// The placement policy KatiKati's own desktop boxes are running.
    public var widgetLayout: WidgetLayoutPublication

    public init(schemaVersion: Int = BridgeContract.schemaVersion, peer: BridgePeer,
                delegatedSurfaces: [BridgeSurface] = [], wallpaperHandoff: WallpaperHandoff = WallpaperHandoff(),
                sharedData: SharedData = SharedData(), lockScreen: LockScreenState = LockScreenState(),
                dockBands: [DockBand] = [], widgetLayout: WidgetLayoutPublication = WidgetLayoutPublication(),
                clearanceBands: [ClearanceBand] = [], weatherPreferences: WeatherPreferenceSync? = nil) {
        self.schemaVersion = schemaVersion
        self.peer = peer
        self.delegatedSurfaces = delegatedSurfaces
        self.wallpaperHandoff = wallpaperHandoff
        self.sharedData = sharedData
        self.lockScreen = lockScreen
        self.dockBands = dockBands
        self.clearanceBands = clearanceBands
        self.weatherPreferences = weatherPreferences
        self.widgetLayout = widgetLayout
    }

    public func delegates(_ surface: BridgeSurface) -> Bool { delegatedSurfaces.contains(surface) }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, peer, delegatedSurfaces, wallpaperHandoff, sharedData, lockScreen
        case dockBands, widgetLayout, clearanceBands, weatherPreferences
    }

    /// Fields added after the contract shipped decode as their documented default, so a file
    /// written by an older peer keeps working instead of failing the whole read.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? BridgeContract.schemaVersion
        peer = try container.decodeIfPresent(BridgePeer.self, forKey: .peer)
            ?? BridgePeer(pid: 0, bundleIdentifier: "", updatedAt: 0)
        delegatedSurfaces = try container.decodeIfPresent([BridgeSurface].self, forKey: .delegatedSurfaces) ?? []
        wallpaperHandoff = try container.decodeIfPresent(WallpaperHandoff.self, forKey: .wallpaperHandoff)
            ?? WallpaperHandoff()
        sharedData = try container.decodeIfPresent(SharedData.self, forKey: .sharedData) ?? SharedData()
        lockScreen = try container.decodeIfPresent(LockScreenState.self, forKey: .lockScreen)
            ?? LockScreenState()
        dockBands = try container.decodeIfPresent([DockBand].self, forKey: .dockBands) ?? []
        clearanceBands = try container.decodeIfPresent([ClearanceBand].self, forKey: .clearanceBands) ?? []
        weatherPreferences = try container.decodeIfPresent(WeatherPreferenceSync.self,
                                                           forKey: .weatherPreferences)
        widgetLayout = try container.decodeIfPresent(WidgetLayoutPublication.self, forKey: .widgetLayout)
            ?? WidgetLayoutPublication()
    }

    /// Encode `nil` preferences as an explicit JSON `null` so the file's merge-on-write keeps the
    /// field absent instead of resurrecting the last city after weather data goes away.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(peer, forKey: .peer)
        try container.encode(delegatedSurfaces, forKey: .delegatedSurfaces)
        try container.encode(wallpaperHandoff, forKey: .wallpaperHandoff)
        try container.encode(sharedData, forKey: .sharedData)
        try container.encode(lockScreen, forKey: .lockScreen)
        try container.encode(dockBands, forKey: .dockBands)
        try container.encode(widgetLayout, forKey: .widgetLayout)
        try container.encode(clearanceBands, forKey: .clearanceBands)
        if let weatherPreferences {
            try container.encode(weatherPreferences, forKey: .weatherPreferences)
        } else {
            try container.encodeNil(forKey: .weatherPreferences)
        }
    }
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

public enum InlineWidgetKind: String, Sendable {
    case clock, dayProgress

    public static let sharingKey = "com.wijeti.shareInlineWidgets"
}

public struct WidgetPublication: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var hidden: Bool
    public var screens: [Int]
    public var inBackground: Bool
    public var frame: WidgetSlot?
    /// Optional capability. Older readers ignore it and unknown renderers stay unavailable.
    public var inlineRenderer: String?

    public var inlineKind: InlineWidgetKind? {
        guard !hidden else { return nil }
        return inlineRenderer.flatMap(InlineWidgetKind.init(rawValue:))
    }

    public init(id: String, title: String = "", hidden: Bool = false, screens: [Int] = [],
                inBackground: Bool = false, frame: WidgetSlot? = nil, inlineKind: InlineWidgetKind? = nil) {
        self.id = id
        self.title = title
        self.hidden = hidden
        self.screens = screens
        self.inBackground = inBackground
        self.frame = frame
        self.inlineRenderer = inlineKind?.rawValue
    }
}

public struct WallpaperPublication: Codable, Equatable, Sendable {
    public var mode: String
    public var owner: String?
    public var accentHexes: [String]
    public var paintedAt: TimeInterval?
    public var paintedFile: String?
    /// Perceived brightness of the painted desktop (`0` dark, `1` light), so KatiKati can pick
    /// glass contrast and dock accents that stay legible.
    public var luminance: Double?

    public init(mode: String = "off", owner: String? = nil, accentHexes: [String] = [],
                paintedAt: TimeInterval? = nil, paintedFile: String? = nil, luminance: Double? = nil) {
        self.mode = mode
        self.owner = owner
        self.accentHexes = accentHexes
        self.paintedAt = paintedAt
        self.paintedFile = paintedFile
        self.luminance = luminance
    }
}

public struct WijetiBridgeState: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var peer: BridgePeer
    public var claimedSurfaces: [BridgeSurface]
    public var wallpaper: WallpaperPublication
    public var widgets: [WidgetPublication]
    public var lockScreenTokens: [String: String]
    /// The placement policy Wijeti's desktop widgets are running.
    public var widgetLayout: WidgetLayoutPublication
    /// Visible widget id → `WidgetRole` raw value. Lets KatiKati see that Wijeti already owns a
    /// semantic surface (for example `nowPlaying`) without parsing each widget's manifest.
    public var widgetRoles: [String: String]
    /// The safe area Wijeti actually places inside, per display UUID.
    public var safeAreas: [SafeAreaPublication]
    /// True while the screen is locked, so KatiKati can pause live Notch and SideDeck updates.
    public var isScreenLocked: Bool
    /// User edits made in Wijeti that KatiKati should adopt (units or location).
    public var weatherPreferences: WeatherPreferenceSync?

    public init(schemaVersion: Int = BridgeContract.schemaVersion, peer: BridgePeer,
                claimedSurfaces: [BridgeSurface] = [], wallpaper: WallpaperPublication = WallpaperPublication(),
                widgets: [WidgetPublication] = [], lockScreenTokens: [String: String] = [:],
                widgetLayout: WidgetLayoutPublication = WidgetLayoutPublication(),
                widgetRoles: [String: String] = [:], safeAreas: [SafeAreaPublication] = [],
                isScreenLocked: Bool = false, weatherPreferences: WeatherPreferenceSync? = nil) {
        self.schemaVersion = schemaVersion
        self.peer = peer
        self.claimedSurfaces = claimedSurfaces
        self.wallpaper = wallpaper
        self.widgets = widgets
        self.lockScreenTokens = lockScreenTokens
        self.widgetLayout = widgetLayout
        self.widgetRoles = widgetRoles
        self.safeAreas = safeAreas
        self.isScreenLocked = isScreenLocked
        self.weatherPreferences = weatherPreferences
    }

    public func claims(_ surface: BridgeSurface) -> Bool { claimedSurfaces.contains(surface) }

    public mutating func updateWallpaper(_ publication: WallpaperPublication, claimed: Bool, peer: BridgePeer) {
        self.peer = peer
        wallpaper = publication
        var surfaces = Set(claimedSurfaces)
        if claimed { surfaces.insert(.wallpaper) } else { surfaces.remove(.wallpaper) }
        claimedSurfaces = BridgeSurface.allCases.filter { surfaces.contains($0) }
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, peer, claimedSurfaces, wallpaper, widgets, lockScreenTokens, widgetLayout
        case widgetRoles, safeAreas, isScreenLocked, weatherPreferences
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? BridgeContract.schemaVersion
        peer = try container.decodeIfPresent(BridgePeer.self, forKey: .peer)
            ?? BridgePeer(pid: 0, bundleIdentifier: "", updatedAt: 0)
        claimedSurfaces = try container.decodeIfPresent([BridgeSurface].self, forKey: .claimedSurfaces) ?? []
        wallpaper = try container.decodeIfPresent(WallpaperPublication.self, forKey: .wallpaper)
            ?? WallpaperPublication()
        widgets = try container.decodeIfPresent([WidgetPublication].self, forKey: .widgets) ?? []
        lockScreenTokens = try container.decodeIfPresent([String: String].self, forKey: .lockScreenTokens) ?? [:]
        widgetLayout = try container.decodeIfPresent(WidgetLayoutPublication.self, forKey: .widgetLayout)
            ?? WidgetLayoutPublication()
        // Added after the first bridge files existed; an older writer must still load.
        widgetRoles = try container.decodeIfPresent([String: String].self, forKey: .widgetRoles) ?? [:]
        safeAreas = try container.decodeIfPresent([SafeAreaPublication].self, forKey: .safeAreas) ?? []
        isScreenLocked = try container.decodeIfPresent(Bool.self, forKey: .isScreenLocked) ?? false
        weatherPreferences = try container.decodeIfPresent(WeatherPreferenceSync.self,
                                                           forKey: .weatherPreferences)
    }

    /// Encode nil preferences as explicit JSON `null` so merge-on-write cannot resurrect a stale
    /// edit after Wijeti clears or resets them.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(peer, forKey: .peer)
        try container.encode(claimedSurfaces, forKey: .claimedSurfaces)
        try container.encode(wallpaper, forKey: .wallpaper)
        try container.encode(widgets, forKey: .widgets)
        try container.encode(lockScreenTokens, forKey: .lockScreenTokens)
        try container.encode(widgetLayout, forKey: .widgetLayout)
        try container.encode(widgetRoles, forKey: .widgetRoles)
        try container.encode(safeAreas, forKey: .safeAreas)
        try container.encode(isScreenLocked, forKey: .isScreenLocked)
        if let weatherPreferences {
            try container.encode(weatherPreferences, forKey: .weatherPreferences)
        } else {
            try container.encodeNil(forKey: .weatherPreferences)
        }
    }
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
        case (false, true): return wijetiRunning ? .conflict : .katiKati
        case (false, false): return .katiKati
        }
    }
}

// MARK: - wijeti:// actions

public enum WijetiAction: Equatable, Sendable {
    case library(category: String?)
    case addWidget(id: String)
    case wallpaperFolder(path: String?)
    /// Switch to a saved scene preset (`wijeti://scene/<id>`).
    case scene(id: String)
    /// Turn Calm Desktop on or off (`wijeti://calm/on`, `wijeti://calm/off`).
    case calm(Bool)
    /// Pause, resume, or step the live video wallpaper (`wijeti://playback/<command>`).
    case playback(PlaybackCommand)
    /// Re-run every widget's command (`wijeti://refresh`).
    case refresh
    /// Reload every widget from disk (`wijeti://reload`).
    case reload
    /// Lock or unlock every widget (`wijeti://lock/on`, `wijeti://lock/off`).
    case lockAll(Bool)
    /// Let widgets receive clicks or stay click-through (`wijeti://interactive/on|off`).
    case interactive(Bool)
    /// Open or close Edit Desktop Layout (`wijeti://layout/on|off`).
    case layout(Bool)
}

public enum PlaybackCommand: String, Codable, Equatable, Sendable {
    case pause
    case resume
    case next
    case previous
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
        case .scene(let id):
            components.host = "scene"
            components.path = "/" + id
        case .calm(let enabled):
            components.host = "calm"
            components.path = "/" + (enabled ? "on" : "off")
        case .playback(let command):
            components.host = "playback"
            components.path = "/" + command.rawValue
        case .refresh:
            components.host = "refresh"
        case .reload:
            components.host = "reload"
        case .lockAll(let enabled):
            components.host = "lock"
            components.path = "/" + (enabled ? "on" : "off")
        case .interactive(let enabled):
            components.host = "interactive"
            components.path = "/" + (enabled ? "on" : "off")
        case .layout(let enabled):
            components.host = "layout"
            components.path = "/" + (enabled ? "on" : "off")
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
        func flag() -> Bool? {
            let value = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            switch value {
            case "on", "true", "1", "": return true
            case "off", "false", "0": return false
            default: return nil
            }
        }
        switch destination {
        case "library": return .library(category: query("category"))
        case "add-widget": return query("id").map { WijetiAction.addWidget(id: $0) }
        case "wallpaper": return .wallpaperFolder(path: query("path"))
        case "scene":
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return id.isEmpty ? nil : .scene(id: id)
        case "calm": return flag().map(WijetiAction.calm)
        case "lock": return flag().map(WijetiAction.lockAll)
        case "interactive": return flag().map(WijetiAction.interactive)
        case "layout": return flag().map(WijetiAction.layout)
        case "refresh": return .refresh
        case "reload": return .reload
        case "playback":
            let value = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            return PlaybackCommand(rawValue: value).map { WijetiAction.playback($0) }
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
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let tempURL = parent.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        guard FileManager.default.createFile(
            atPath: tempURL.path,
            contents: data,
            attributes: [.posixPermissions: 0o600]
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
        } else {
            try FileManager.default.moveItem(at: tempURL, to: url)
        }
    }

    public func remove() throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }
}
