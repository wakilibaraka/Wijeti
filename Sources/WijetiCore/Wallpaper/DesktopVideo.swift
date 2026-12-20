import CoreGraphics
import Foundation

// MARK: - Settings

/// How video wallpapers behave. Persisted next to `Wallpaper.json`, in its own file, so the
/// still-picture engine and the video engine never rewrite each other's preferences.
public struct DesktopVideoSettings: Codable, Equatable, Sendable {
    public enum Transition: String, Codable, CaseIterable, Sendable {
        case cut, crossfade
    }

    /// Play the remote URL, or prefer a downloaded copy when one exists.
    public enum PlaybackSource: String, Codable, CaseIterable, Sendable {
        case stream, cache
    }

    public var isEnabled: Bool
    /// Where the user's own `.mp4`/`.mov` files live.
    public var videosFolder: String?
    /// Where the last imported Aerial manifest was cached, so the catalogue survives a launch.
    public var cataloguePath: String?
    public var playlist: [WallpaperVideo]
    public var arrangement: DisplayArrangement
    /// Playback rate while the desktop is visible. 240 fps aerials look best slowed down.
    public var playbackRate: Double
    /// Degrees clockwise applied to every video (0/90/180/270).
    public var rotation: Int
    public var transition: Transition
    public var transitionDuration: Double
    public var autoAdvance: Bool
    public var autoAdvanceInterval: Double
    /// Advance the item even while playback is paused by a guard.
    public var advanceWhilePaused: Bool
    public var guards: PlaybackGuards
    /// Stream from the CDN, or use locally cached files when available.
    public var playbackSource: PlaybackSource
    /// Disk budget for downloaded scenes.
    public var cacheQuotaBytes: Int64
    /// User-added mp4/HLS streams, played after the catalogue's scenes.
    public var feeds: [LiveFeed]

    public static let `default` = DesktopVideoSettings(
        isEnabled: false,
        videosFolder: nil,
        cataloguePath: nil,
        playlist: [],
        arrangement: .independent,
        playbackRate: 1.0,
        rotation: 0,
        transition: .crossfade,
        transitionDuration: 1.2,
        autoAdvance: false,
        autoAdvanceInterval: 120,
        advanceWhilePaused: true,
        guards: PlaybackGuards(),
        playbackSource: .stream,
        cacheQuotaBytes: VideoCacheManager.defaultQuotaBytes,
        feeds: []
    )

    public init(
        isEnabled: Bool,
        videosFolder: String?,
        cataloguePath: String?,
        playlist: [WallpaperVideo],
        arrangement: DisplayArrangement,
        playbackRate: Double,
        rotation: Int,
        transition: Transition,
        transitionDuration: Double,
        autoAdvance: Bool,
        autoAdvanceInterval: Double,
        advanceWhilePaused: Bool,
        guards: PlaybackGuards,
        playbackSource: PlaybackSource = .stream,
        cacheQuotaBytes: Int64 = VideoCacheManager.defaultQuotaBytes,
        feeds: [LiveFeed] = []
    ) {
        self.isEnabled = isEnabled
        self.videosFolder = videosFolder
        self.cataloguePath = cataloguePath
        self.playlist = playlist
        self.arrangement = arrangement
        self.playbackRate = playbackRate
        self.rotation = rotation
        self.transition = transition
        self.transitionDuration = transitionDuration
        self.autoAdvance = autoAdvance
        self.autoAdvanceInterval = autoAdvanceInterval
        self.advanceWhilePaused = advanceWhilePaused
        self.guards = guards
        self.playbackSource = playbackSource
        self.cacheQuotaBytes = cacheQuotaBytes
        self.feeds = feeds
    }

    /// Every field defaults, so a file from an older build still loads and an unknown
    /// arrangement reads as Independent instead of leaving the desktop unpainted.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Self.default
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? fallback.isEnabled
        videosFolder = try container.decodeIfPresent(String.self, forKey: .videosFolder)
        cataloguePath = try container.decodeIfPresent(String.self, forKey: .cataloguePath)
        playlist = try container.decodeIfPresent([WallpaperVideo].self, forKey: .playlist) ?? []
        arrangement = (try container.decodeIfPresent(String.self, forKey: .arrangement))
            .flatMap(DisplayArrangement.init(rawValue:)) ?? fallback.arrangement
        playbackRate = try container.decodeIfPresent(Double.self, forKey: .playbackRate) ?? fallback.playbackRate
        rotation = try container.decodeIfPresent(Int.self, forKey: .rotation) ?? 0
        transition = (try container.decodeIfPresent(String.self, forKey: .transition))
            .flatMap(Transition.init(rawValue:)) ?? fallback.transition
        transitionDuration = try container.decodeIfPresent(Double.self, forKey: .transitionDuration) ?? fallback.transitionDuration
        autoAdvance = try container.decodeIfPresent(Bool.self, forKey: .autoAdvance) ?? false
        autoAdvanceInterval = try container.decodeIfPresent(Double.self, forKey: .autoAdvanceInterval) ?? fallback.autoAdvanceInterval
        advanceWhilePaused = try container.decodeIfPresent(Bool.self, forKey: .advanceWhilePaused) ?? true
        guards = try container.decodeIfPresent(PlaybackGuards.self, forKey: .guards) ?? PlaybackGuards()
        playbackSource = (try container.decodeIfPresent(String.self, forKey: .playbackSource))
            .flatMap(PlaybackSource.init(rawValue:)) ?? .stream
        cacheQuotaBytes = try container.decodeIfPresent(Int64.self, forKey: .cacheQuotaBytes)
            ?? VideoCacheManager.defaultQuotaBytes
        feeds = try container.decodeIfPresent([LiveFeed].self, forKey: .feeds) ?? []
    }

    /// Clamped to a sane disk budget: zero would make every cache attempt evict itself.
    public var clampedCacheQuota: Int64 {
        min(max(cacheQuotaBytes, 1_024 * 1_024 * 1_024), 200 * 1_024 * 1_024 * 1_024)
    }

    /// Clamped on the way in and out: a rate of 0 would freeze the picture and 5× looks broken.
    public var clampedRate: Double { min(max(playbackRate, 0.25), 2.0) }
    public var clampedInterval: Double { min(max(autoAdvanceInterval, 15), 3_600) }
    public var clampedRotation: Int {
        let normalised = ((rotation % 360) + 360) % 360
        return [0, 90, 180, 270].contains(normalised) ? normalised : 0
    }
}

public final class DesktopVideoSettingsStore {
    private let url: URL
    private let lock = NSRecursiveLock()

    public init(url: URL) {
        self.url = url
    }

    public var fileURL: URL { url }

    public func load() -> DesktopVideoSettings {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(DesktopVideoSettings.self, from: data)
        else { return .default }
        return settings
    }

    public func save(_ settings: DesktopVideoSettings) throws {
        lock.lock(); defer { lock.unlock() }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
    }
}

// MARK: - Multi-display arrangement

public enum DisplayArrangement: String, Codable, CaseIterable, Sendable {
    /// A different scene per display.
    case independent
    /// The same scene, played in step, on every display.
    case cloned
    /// The same scene, with alternating displays horizontally flipped.
    case mirrored
    /// One continuous picture sliced across the whole desktop.
    case spanned

    public var title: String {
        switch self {
        case .independent: return "Independent"
        case .cloned: return "Cloned"
        case .mirrored: return "Mirrored"
        case .spanned: return "Spanned"
        }
    }
}

/// One screen's rectangle in the global desktop coordinate space (AppKit: origin bottom-left).
public struct DisplayGeometry: Equatable, Sendable {
    public let id: String
    public let frame: CGRect

    public init(id: String, frame: CGRect) {
        self.id = id
        self.frame = frame
    }
}

/// Where a display's portion of a shared scene sits, in the shared scene's own coordinates.
public struct DisplaySlice: Equatable, Sendable {
    /// The whole desktop's bounding box, normalised to its own origin.
    public let canvas: CGRect
    /// This display's rectangle inside `canvas`.
    public let slice: CGRect
    /// Mirrored displays flip horizontally so a moving subject flows across the bezel.
    public let isFlipped: Bool
}

public enum DisplayTopology {
    /// The bounding box of every display, in the same space as the frames.
    public static func canvas(for displays: [DisplayGeometry]) -> CGRect {
        displays.reduce(CGRect.null) { $0.union($1.frame) }
    }

    /// The slice for one display. `nil` for an unknown display, and for the single-scene
    /// arrangements when the display is not in the list.
    public static func slice(
        for display: DisplayGeometry,
        among displays: [DisplayGeometry],
        arrangement: DisplayArrangement
    ) -> DisplaySlice? {
        let canvas = canvas(for: displays)
        guard !canvas.isNull, canvas.width > 0, canvas.height > 0,
              let index = displays.firstIndex(of: display)
        else { return nil }
        switch arrangement {
        case .independent, .cloned, .mirrored:
            // Each display fills its own window with one complete picture; the shared desktop
            // bounding box only matters for `spanned`.
            return DisplaySlice(canvas: CGRect(origin: .zero, size: display.frame.size),
                                slice: CGRect(origin: .zero, size: display.frame.size),
                                isFlipped: arrangement == .mirrored && index % 2 == 1)
        case .spanned:
            let local = display.frame.offsetBy(dx: -canvas.minX, dy: -canvas.minY)
            return DisplaySlice(canvas: CGRect(origin: .zero, size: canvas.size),
                                slice: local,
                                isFlipped: false)
        }
    }
}

// MARK: - Guards

/// What pauses the video. Off by default except thermal pressure, which protects the machine.
public struct PlaybackGuards: Codable, Equatable, Sendable {
    public var pauseWhenCovered: Bool
    /// Fraction of a display that has to be covered before playback pauses (0…1).
    public var coverageThreshold: Double
    public var pauseOnBattery: Bool
    public var pauseInLowPowerMode: Bool
    public var pauseUnderThermalPressure: Bool
    public var pauseWhileCameraInUse: Bool

    public init(
        pauseWhenCovered: Bool = true,
        coverageThreshold: Double = 0.6,
        pauseOnBattery: Bool = false,
        pauseInLowPowerMode: Bool = false,
        pauseUnderThermalPressure: Bool = true,
        pauseWhileCameraInUse: Bool = false
    ) {
        self.pauseWhenCovered = pauseWhenCovered
        self.coverageThreshold = coverageThreshold
        self.pauseOnBattery = pauseOnBattery
        self.pauseInLowPowerMode = pauseInLowPowerMode
        self.pauseUnderThermalPressure = pauseUnderThermalPressure
        self.pauseWhileCameraInUse = pauseWhileCameraInUse
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = PlaybackGuards()
        pauseWhenCovered = try container.decodeIfPresent(Bool.self, forKey: .pauseWhenCovered) ?? fallback.pauseWhenCovered
        coverageThreshold = try container.decodeIfPresent(Double.self, forKey: .coverageThreshold) ?? fallback.coverageThreshold
        pauseOnBattery = try container.decodeIfPresent(Bool.self, forKey: .pauseOnBattery) ?? false
        pauseInLowPowerMode = try container.decodeIfPresent(Bool.self, forKey: .pauseInLowPowerMode) ?? false
        pauseUnderThermalPressure = try container.decodeIfPresent(Bool.self, forKey: .pauseUnderThermalPressure) ?? true
        pauseWhileCameraInUse = try container.decodeIfPresent(Bool.self, forKey: .pauseWhileCameraInUse) ?? false
    }

    public var clampedThreshold: Double { min(max(coverageThreshold, 0.1), 1.0) }
}

public enum PauseReason: String, CaseIterable, Sendable {
    case hidden, battery, lowPowerMode, thermalPressure, camera

    public var title: String {
        switch self {
        case .hidden: return "Covered by windows"
        case .battery: return "On battery"
        case .lowPowerMode: return "Low Power Mode"
        case .thermalPressure: return "Thermal pressure"
        case .camera: return "Camera in use"
        }
    }
}

public struct MachineConditions: Equatable, Sendable {
    public var onBattery: Bool
    public var lowPowerMode: Bool
    public var thermalPressure: Bool
    public var cameraInUse: Bool
    /// Worst coverage across the displays, 0…1.
    public var coverage: Double
    /// Coverage for each display UUID. A surface on one display should read its own screen, not
    /// the busiest one, or a covered second screen freezes a deck the user can still see.
    public var displayCoverage: [String: Double]

    public init(onBattery: Bool = false, lowPowerMode: Bool = false,
                thermalPressure: Bool = false, cameraInUse: Bool = false,
                coverage: Double = 0, displayCoverage: [String: Double] = [:]) {
        self.onBattery = onBattery
        self.lowPowerMode = lowPowerMode
        self.thermalPressure = thermalPressure
        self.cameraInUse = cameraInUse
        self.coverage = coverage
        self.displayCoverage = displayCoverage
    }

    /// Coverage of the named display, falling back to the worst coverage when the display is
    /// unknown (or when no display is named).
    public func coverage(for displayID: String?) -> Double {
        guard let displayID, let own = displayCoverage[displayID] else { return coverage }
        return own
    }
}

/// The one decision the engine makes about whether frames should be moving.
public enum PlaybackGuard {
    public static func reasons(
        guards: PlaybackGuards,
        conditions: MachineConditions,
        displayID: String? = nil
    ) -> [PauseReason] {
        var reasons: [PauseReason] = []
        if guards.pauseWhenCovered, conditions.coverage(for: displayID) >= guards.clampedThreshold {
            reasons.append(.hidden)
        }
        if guards.pauseOnBattery, conditions.onBattery { reasons.append(.battery) }
        if guards.pauseInLowPowerMode, conditions.lowPowerMode { reasons.append(.lowPowerMode) }
        if guards.pauseUnderThermalPressure, conditions.thermalPressure { reasons.append(.thermalPressure) }
        if guards.pauseWhileCameraInUse, conditions.cameraInUse { reasons.append(.camera) }
        return reasons
    }

    /// A session override ("play anyway") lasts until the app quits, like Aerial's popover
    /// play button, so a paused wallpapers does not restart behind the next set of windows.
    public static func shouldPlay(guards: PlaybackGuards, conditions: MachineConditions,
                                  manuallyPaused: Bool, overrideActive: Bool) -> Bool {
        guard !manuallyPaused else { return false }
        guard !overrideActive else { return true }
        return reasons(guards: guards, conditions: conditions).isEmpty
    }
}
