import Foundation

/// The three composed looks a Vinyl surface can paint.
public enum VinylSceneVariant: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Daylight studio: natural oak, neutral light, soft directional shadows.
    case listeningRoom = "listening-room"
    /// Warm amber glass lamp, walnut desk and framed art.
    case afterHours = "after-hours"
    /// No room: the deck sits directly on the user's own wallpaper.
    case turntableOnly = "turntable-only"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .listeningRoom: return "Listening Room"
        case .afterHours: return "After Hours"
        case .turntableOnly: return "Turntable Only"
        }
    }

    public var subtitle: String {
        switch self {
        case .listeningRoom: return "Daylight desk, natural oak"
        case .afterHours: return "Warm lamp, walnut desk, framed art"
        case .turntableOnly: return "Deck only, over your wallpaper"
        }
    }

    public var symbol: String {
        switch self {
        case .listeningRoom: return "sun.max.fill"
        case .afterHours: return "lamp.desk.fill"
        case .turntableOnly: return "circle.dashed"
        }
    }

    /// The backdrop picture bundled under `wallpapers/vinyl/`, or `nil` when the deck draws
    /// straight onto the desktop.
    public var backdropName: String? {
        switch self {
        case .listeningRoom: return "listening-room"
        case .afterHours: return "after-hours"
        case .turntableOnly: return nil
        }
    }
}

/// Everything about the Vinyl surface the user can change.
///
/// Stored values are kept as entered; the `clamped*` accessors are what drawing reads, so a
/// hand-edited JSON file cannot spin the platter at 5,000 rpm or shrink the deck to nothing.
public struct VinylSceneConfig: Codable, Equatable, Sendable {
    public var variant: VinylSceneVariant
    /// Hides the room even for a room variant. `turntableOnly` always hides it.
    public var hideBackground: Bool
    public var showAlbumStand: Bool
    public var showNowPlayingStrip: Bool
    public var rpm: Double
    public var turntableScale: Double

    public static let defaultRPM: Double = 33.33
    public static let rpmRange: ClosedRange<Double> = 16...78
    public static let scaleRange: ClosedRange<Double> = 0.7...1.3

    public init(
        variant: VinylSceneVariant = .afterHours,
        hideBackground: Bool = false,
        showAlbumStand: Bool = true,
        showNowPlayingStrip: Bool = true,
        rpm: Double = VinylSceneConfig.defaultRPM,
        turntableScale: Double = 1.0
    ) {
        self.variant = variant
        self.hideBackground = hideBackground
        self.showAlbumStand = showAlbumStand
        self.showNowPlayingStrip = showNowPlayingStrip
        self.rpm = rpm
        self.turntableScale = turntableScale
    }

    private enum CodingKeys: String, CodingKey {
        case variant, hideBackground, showAlbumStand, showNowPlayingStrip, rpm, turntableScale
    }

    /// Tolerant decoding: a file written by a newer build, or one naming a variant this build
    /// does not have, still loads as a usable scene.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = VinylSceneConfig()
        let rawVariant = try container.decodeIfPresent(String.self, forKey: .variant) ?? ""
        variant = VinylSceneVariant(rawValue: rawVariant) ?? fallback.variant
        hideBackground = try container.decodeIfPresent(Bool.self, forKey: .hideBackground)
            ?? fallback.hideBackground
        showAlbumStand = try container.decodeIfPresent(Bool.self, forKey: .showAlbumStand)
            ?? fallback.showAlbumStand
        showNowPlayingStrip = try container.decodeIfPresent(Bool.self, forKey: .showNowPlayingStrip)
            ?? fallback.showNowPlayingStrip
        rpm = try container.decodeIfPresent(Double.self, forKey: .rpm) ?? fallback.rpm
        turntableScale = try container.decodeIfPresent(Double.self, forKey: .turntableScale)
            ?? fallback.turntableScale
    }

    public var clampedRPM: Double {
        min(max(rpm, Self.rpmRange.lowerBound), Self.rpmRange.upperBound)
    }

    public var clampedScale: Double {
        min(max(turntableScale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
    }

    /// `turntableOnly` is the scene's own statement that there is no room; the toggle is what
    /// lets a room scene be made transparent without losing which room it was.
    public var resolvedHidesBackground: Bool {
        hideBackground || variant == .turntableOnly
    }

    public var resolvedBackdropName: String? {
        resolvedHidesBackground ? nil : variant.backdropName
    }
}

/// Persisted Vinyl surface state, in `Vinyl.json` beside the other surface stores.
public struct VinylSettings: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var scene: VinylSceneConfig
    /// The same guard vocabulary the video engine uses, with defaults aimed at a spinning
    /// platter: pause when covered, in Low Power Mode and under thermal pressure.
    public var guards: PlaybackGuards

    public static let defaultGuards = PlaybackGuards(
        pauseWhenCovered: true,
        coverageThreshold: 0.6,
        pauseOnBattery: false,
        pauseInLowPowerMode: true,
        pauseUnderThermalPressure: true,
        pauseWhileCameraInUse: false
    )

    public init(
        isEnabled: Bool = false,
        scene: VinylSceneConfig = VinylSceneConfig(),
        guards: PlaybackGuards = VinylSettings.defaultGuards
    ) {
        self.isEnabled = isEnabled
        self.scene = scene
        self.guards = guards
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, scene, guards
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        scene = try container.decodeIfPresent(VinylSceneConfig.self, forKey: .scene)
            ?? VinylSceneConfig()
        guards = try container.decodeIfPresent(PlaybackGuards.self, forKey: .guards)
            ?? VinylSettings.defaultGuards
    }
}

public final class VinylSettingsStore {
    private let url: URL
    private let lock = NSRecursiveLock()

    public init(url: URL) {
        self.url = url
    }

    public var fileURL: URL { url }

    public func load() -> VinylSettings {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url) else { return VinylSettings() }
        return (try? JSONDecoder().decode(VinylSettings.self, from: data)) ?? VinylSettings()
    }

    public func save(_ settings: VinylSettings) throws {
        lock.lock(); defer { lock.unlock() }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
    }
}
