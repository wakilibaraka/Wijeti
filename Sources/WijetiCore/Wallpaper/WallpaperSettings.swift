import Foundation

/// What the wallpaper follows and where its pictures live. Persisted as JSON next to the widget
/// settings, written atomically so partial writes never corrupt state.
public struct WallpaperSettings: Codable, Equatable, Sendable {
    public var mode: WallpaperMode
    public var folderPath: String?
    public var latitude: Double?
    public var longitude: Double?

    /// A phase chosen by hand, for previewing a pack. `nil` follows the sun.
    public var phaseOverride: WallpaperPhase?
    /// Sky chosen by hand. `nil` takes the bridge's weather when KatiKati supplies one.
    public var conditionOverride: WeatherCondition?
    /// Locked weather mood (`WallpaperMood` raw value). Nil keeps pack behaviour.
    public var mood: String?
    /// Procedural scene terrain (`WallpaperTerrain` raw value). Nil keeps pack behaviour.
    public var terrain: String?
    /// Small Animation cloud drift over a procedural scene.
    public var animate: Bool

    public init(
        mode: WallpaperMode = .off,
        folderPath: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        phaseOverride: WallpaperPhase? = nil,
        conditionOverride: WeatherCondition? = nil,
        mood: String? = nil,
        terrain: String? = nil,
        animate: Bool = false
    ) {
        self.mode = mode
        self.folderPath = folderPath
        self.latitude = latitude
        self.longitude = longitude
        self.phaseOverride = phaseOverride
        self.conditionOverride = conditionOverride
        self.mood = mood
        self.terrain = terrain
        self.animate = animate
    }

    private enum CodingKeys: String, CodingKey {
        case mode, folderPath, latitude, longitude, phaseOverride, conditionOverride
        case mood, terrain, animate
    }

    /// Every field defaults, so a file written by an older or newer build still loads and an
    /// unknown mode reads as `off` rather than animating someone's desktop.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawMode = try container.decodeIfPresent(String.self, forKey: .mode) ?? ""
        mode = WallpaperMode(rawValue: rawMode) ?? .off
        folderPath = try container.decodeIfPresent(String.self, forKey: .folderPath)
        latitude = try container.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try container.decodeIfPresent(Double.self, forKey: .longitude)
        let rawPhase = try container.decodeIfPresent(String.self, forKey: .phaseOverride)
        phaseOverride = rawPhase.flatMap(WallpaperPhase.init(rawValue:))
        let rawCondition = try container.decodeIfPresent(String.self, forKey: .conditionOverride)
        conditionOverride = rawCondition.flatMap(WeatherCondition.init(rawValue:))
        mood = try container.decodeIfPresent(String.self, forKey: .mood)
        terrain = try container.decodeIfPresent(String.self, forKey: .terrain)
        animate = try container.decodeIfPresent(Bool.self, forKey: .animate) ?? false
    }

    public var folderURL: URL? {
        guard let folderPath, !folderPath.isEmpty else { return nil }
        return URL(fileURLWithPath: (folderPath as NSString).expandingTildeInPath, isDirectory: true)
    }
}

public final class WallpaperSettingsStore {
    private let url: URL
    private let lock = NSRecursiveLock()

    public init(url: URL) {
        self.url = url
    }

    public var fileURL: URL { url }

    public func load() -> WallpaperSettings {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url) else { return WallpaperSettings() }
        return (try? JSONDecoder().decode(WallpaperSettings.self, from: data)) ?? WallpaperSettings()
    }

    public func save(_ settings: WallpaperSettings) throws {
        lock.lock(); defer { lock.unlock() }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
    }

    @discardableResult
    public func update(_ mutate: (inout WallpaperSettings) -> Void) throws -> WallpaperSettings {
        lock.lock(); defer { lock.unlock() }
        var settings = load()
        mutate(&settings)
        try save(settings)
        return settings
    }
}

/// The user's own desktop pictures, per display, as captured before Wijeti painted anything.
///
/// This is the structure the two-phase hand-off rides on: KatiKati captures, restores and
/// publishes the URLs; Wijeti *adopts* them. Capturing again after a hand-off would store a
/// KatiKati-rendered frame as the user's original wallpaper, so adoption is the only path from
/// `.released` forward.
public struct WallpaperCapture: Codable, Equatable, Sendable {
    public var originalURLsByDisplayUUID: [String: String]
    public private(set) var sceneDisplayOrder: [String]?

    /// Keeps the slot of an unplugged display available when it reconnects.
    public mutating func registerSceneDisplays(_ displayUUIDs: [String]) {
        let known = sceneDisplayOrder ?? []
        sceneDisplayOrder = known + Set(displayUUIDs).subtracting(known).sorted()
    }

    public init(originalURLsByDisplayUUID: [String: String] = [:]) {
        self.originalURLsByDisplayUUID = originalURLsByDisplayUUID
    }

    public var isEmpty: Bool { originalURLsByDisplayUUID.isEmpty }

    /// Records a desktop picture unless one is already known for that display: the first
    /// capture wins, so a second paint never overwrites the user's real picture with our own.
    public mutating func capture(displayUUID: String, url: String) {
        guard originalURLsByDisplayUUID[displayUUID] == nil else { return }
        originalURLsByDisplayUUID[displayUUID] = url
    }

    /// Releases a display's captured original after it has been restored or handed back to a
    /// user-chosen picture, while keeping `sceneDisplayOrder` intact across reconnects.
    public mutating func releaseOriginal(forDisplayUUID uuid: String) {
        originalURLsByDisplayUUID.removeValue(forKey: uuid)
    }

    /// Takes the hand-off's URLs verbatim. Returns the displays it learned about.
    @discardableResult
    public mutating func adopt(from handoff: WallpaperHandoff) -> [String] {
        guard handoff.phase == .released || handoff.phase == .ownedByWijeti else { return [] }
        var adopted: [String] = []
        for (uuid, url) in handoff.originalURLsByDisplayUUID
        where originalURLsByDisplayUUID[uuid] != url {
            originalURLsByDisplayUUID[uuid] = url
            adopted.append(uuid)
        }
        return adopted.sorted()
    }

    public func urls(forDisplayUUID uuid: String) -> URL? {
        guard let raw = originalURLsByDisplayUUID[uuid] else { return nil }
        return URL(string: raw)
    }
}

public final class WallpaperCaptureStore {
    private let url: URL
    private let lock = NSRecursiveLock()

    public init(url: URL) {
        self.url = url
    }

    public var fileURL: URL { url }

    public func load() -> WallpaperCapture {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url),
              let capture = try? JSONDecoder().decode(WallpaperCapture.self, from: data)
        else { return WallpaperCapture() }
        return capture
    }

    public func save(_ capture: WallpaperCapture) throws {
        lock.lock(); defer { lock.unlock() }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(capture).write(to: url, options: .atomic)
        for (uuid, raw) in capture.originalURLsByDisplayUUID {
            backupOriginalIfNeeded(displayUUID: uuid, urlString: raw)
        }
    }

    // MARK: - Verified originals

    /// Copies still-readable originals beside the capture file, so a later cleanup by another app
    /// cannot leave the user with no picture to return to. First backup wins.
    public var backupDirectoryURL: URL {
        url.deletingLastPathComponent().appendingPathComponent("OriginalWallpapers", isDirectory: true)
    }

    public func backupURL(forDisplayUUID uuid: String, originalURL: URL) -> URL {
        let safeUUID = uuid.replacingOccurrences(of: "/", with: "-")
        let ext = originalURL.pathExtension.isEmpty ? "img" : originalURL.pathExtension
        let stem = url.deletingPathExtension().lastPathComponent
        return backupDirectoryURL.appendingPathComponent("\(stem)-\(safeUUID).\(ext)")
    }

    public func removeBackup(forDisplayUUID uuid: String, originalURL: URL) {
        let backup = backupURL(forDisplayUUID: uuid, originalURL: originalURL)
        try? FileManager.default.removeItem(at: backup)
    }

    private func backupOriginalIfNeeded(displayUUID: String, urlString: String) {
        guard let original = URL(string: urlString), original.isFileURL,
              FileManager.default.fileExists(atPath: original.path) else { return }
        let backup = backupURL(forDisplayUUID: displayUUID, originalURL: original)
        guard !FileManager.default.fileExists(atPath: backup.path) else { return }
        do {
            try FileManager.default.createDirectory(at: backupDirectoryURL, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: original, to: backup)
        } catch {
            // A read-only source or full disk must not prevent the capture JSON from saving. The
            // original URL remains the first choice on restore; this copy is only a fallback.
        }
    }

    /// A readable original for this display: the captured URL when it still exists, else the
    /// verified backup copy. Returns nil when neither can be read.
    public func resolvedURL(forDisplayUUID uuid: String, in capture: WallpaperCapture) -> URL? {
        guard let original = capture.urls(forDisplayUUID: uuid) else { return nil }
        if original.isFileURL, FileManager.default.fileExists(atPath: original.path) {
            return original
        }
        let backup = backupURL(forDisplayUUID: uuid, originalURL: original)
        if FileManager.default.fileExists(atPath: backup.path) { return backup }
        return nil
    }

    /// macOS's own default desktop picture, used only when no original or verified backup exists.
    public static var systemFallbackCandidates: [String] {
        [
            "/System/Library/CoreServices/DefaultDesktop.heic",
            "/System/Library/Desktop Pictures/.default/DefaultAerial.heic",
        ]
    }

    public static func existingSystemFallbackURL(
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL? {
        systemFallbackCandidates.first(where: fileExists).map { URL(fileURLWithPath: $0) }
    }
}
