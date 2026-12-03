import Foundation

/// One playable scene, whatever its source. The live-video engine only ever sees this type, so
/// Aerial catalogues, files in the user's own folder and live feeds are interchangeable.
public struct WallpaperVideo: Codable, Equatable, Identifiable, Sendable {
    public enum Source: String, Codable, Sendable {
        /// A 4K/240 fps aerial from an Apple or community manifest.
        case aerial
        /// A file in the user's own videos folder.
        case local
        /// An HLS `.m3u8` or a direct HTTPS video stream.
        case live
    }

    public var id: String
    public var title: String
    /// Aerial's location/caption line, e.g. "Sunset flight around downtown Miami".
    public var caption: String?
    /// Which part of the day the footage was shot for, when the catalogue says.
    public var timeOfDay: WallpaperPhase?
    /// Aerial's scene tag (city, coast, space, …), shown as the category.
    public var scene: String?
    /// The manifest/pack the scene came from, so several packs can be filtered apart.
    public var pack: String?
    public var url: URL
    public var source: Source
    /// Seconds per item; `nil` uses the playlist's own interval.
    public var duration: TimeInterval?
    /// Degrees clockwise: 0, 90, 180 or 270. For footage with inverted metadata.
    public var rotation: Int

    public init(
        id: String,
        title: String,
        caption: String? = nil,
        timeOfDay: WallpaperPhase? = nil,
        scene: String? = nil,
        pack: String? = nil,
        url: URL,
        source: Source,
        duration: TimeInterval? = nil,
        rotation: Int = 0
    ) {
        self.id = id
        self.title = title
        self.caption = caption
        self.timeOfDay = timeOfDay
        self.scene = scene
        self.pack = pack
        self.url = url
        self.source = source
        self.duration = duration
        self.rotation = rotation
    }

    /// True for streams that never end, so the engine does not loop or auto-advance them.
    public var isLive: Bool {
        source == .live || url.pathExtension.lowercased() == "m3u8"
    }
}

/// The catalogue browser's filters, kept in Core so the grid's behaviour is tested rather than
/// living only inside a SwiftUI view.
public struct AerialCatalogFilter: Equatable, Sendable {
    public var phase: WallpaperPhase?
    public var scene: String?
    public var pack: String?
    public var cachedOnly: Bool

    public init(phase: WallpaperPhase? = nil, scene: String? = nil, pack: String? = nil,
                cachedOnly: Bool = false) {
        self.phase = phase
        self.scene = scene
        self.pack = pack
        self.cachedOnly = cachedOnly
    }

    public var isActive: Bool {
        phase != nil || scene != nil || pack != nil || cachedOnly
    }

    public func apply(to videos: [WallpaperVideo],
                      isCached: (WallpaperVideo) -> Bool = { _ in false }) -> [WallpaperVideo] {
        videos.filter { video in
            if let phase, video.timeOfDay != phase { return false }
            if let scene, video.scene != scene { return false }
            if let pack, video.pack != pack { return false }
            if cachedOnly, !isCached(video) { return false }
            return true
        }
    }

    public static func scenes(in videos: [WallpaperVideo]) -> [String] {
        Set(videos.compactMap(\.scene).filter { !$0.isEmpty }).sorted()
    }

    public static func packs(in videos: [WallpaperVideo]) -> [String] {
        Set(videos.compactMap(\.pack).filter { !$0.isEmpty }).sorted()
    }

    public static func phases(in videos: [WallpaperVideo]) -> [WallpaperPhase] {
        let present = Set(videos.compactMap(\.timeOfDay))
        return WallpaperPhase.allCases.filter { present.contains($0) }
    }
}

// MARK: - Aerial manifests

/// A parser for the two manifest shapes in the wild:
///
/// * Aerial / AerialCommunity `{ "assets": [ … ] }`, with `url-4K-SDR-240FPS`,
///   `url-1080-H264`, `timeOfDay`, `scene` and `pointsOfInterest`.
/// * the older flat array (`[ { "id": …, "src": { "H2654k": … } } ]`) that OrangeJedi's
///   `videos.json` and older Aerial builds ship.
///
/// It reads keys rather than declaring a rigid `Codable` shape, because expansion packs add
/// fields (and miss others) and a strict decoder would refuse a whole pack over one unknown key.
public enum AerialCatalog {
    /// Parses a manifest, returning the videos it describes. Unreadable entries are skipped
    /// rather than failing the file: one bad community URL must not hide the other nineteen.
    public static func parse(data: Data) throws -> [WallpaperVideo] {
        let root = try JSONSerialization.jsonObject(with: data)
        let entries: [[String: Any]]
        if let array = root as? [[String: Any]] {
            entries = array
        } else if let object = root as? [String: Any], let assets = object["assets"] as? [[String: Any]] {
            entries = assets
        } else {
            throw AerialCatalogError.unrecognisedManifest
        }
        return entries.compactMap(video(from:))
    }

    /// Reads one asset. `id` falls back to the URL, so duplicate ids in a pack still play.
    public static func video(from entry: [String: Any]) -> WallpaperVideo? {
        guard let url = url(in: entry) else { return nil }
        let title = (entry["name"] as? String)
            ?? (entry["title"] as? String)
            ?? (entry["accessibilityLabel"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        // The point of interest names the shot; the accessibility label names the place. The
        // place only becomes the caption when the manifest has no shot line at all.
        let caption = firstPointOfInterest(entry["pointsOfInterest"])
            ?? (entry["accessibilityLabel"] as? String).flatMap { $0 == title ? nil : $0 }
        let id = (entry["id"] as? String) ?? url.absoluteString
        let phase = (entry["timeOfDay"] as? String).flatMap(phase(for:))
        let scene = (entry["scene"] as? String) ?? (entry["type"] as? String)
        let isStream = url.pathExtension.lowercased() == "m3u8"
        return WallpaperVideo(
            id: id,
            title: title,
            caption: caption,
            timeOfDay: phase,
            scene: scene,
            url: url,
            source: isStream ? .live : .aerial
        )
    }

    /// Best available rendition. 240 fps first: it is the one that stays smooth when the
    /// wallpaper slows it to a third of real time, which is how an aerial should look.
    static let urlKeys = [
        "url-4K-SDR-240FPS",
        "url-1080-SDR-240FPS",
        "url-4K-SDR",
        "url-1080-SDR",
        "url-1080-H264",
        "url-4K-HDR",
    ]

    static let legacySourceKeys = ["H2654k", "H2644k", "H2651080p", "H2641080p"]

    static func url(in entry: [String: Any]) -> URL? {
        for key in urlKeys {
            if let raw = entry[key] as? String, let url = normalised(raw) { return url }
        }
        if let src = entry["src"] as? [String: Any] {
            for key in legacySourceKeys {
                if let raw = src[key] as? String, let url = normalised(raw) { return url }
            }
        }
        // A manifest that lists a feed directly (`url` or `stream`), e.g. a live playlist.
        for key in ["url", "stream"] {
            if let raw = entry[key] as? String, let url = normalised(raw) { return url }
        }
        return nil
    }

    /// Community manifests write `github.com/...` with no scheme. A URL without a host is not
    /// playable, so the scheme is added rather than the entry being dropped.
    static func normalised(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("//") {
            guard let url = URL(string: "https:" + trimmed),
                  let host = url.host, !host.isEmpty else { return nil }
            return url
        }
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), !scheme.isEmpty {
            guard ["http", "https"].contains(scheme),
                  let host = url.host, !host.isEmpty else { return nil }
            return url
        }
        guard !trimmed.contains("://"),
              let url = URL(string: "https://" + trimmed),
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// Aerial's `timeOfDay` → the five phases Wijeti already paints.
    static func phase(for raw: String) -> WallpaperPhase? {
        switch raw.lowercased() {
        case "sunrise", "dawn": return .dawn
        case "day": return .day
        case "sunset": return .golden
        case "dusk": return .dusk
        case "night": return .night
        default: return WallpaperPhase(rawValue: raw.lowercased())
        }
    }

    /// The first point of interest in playback order, used as the caption line.
    static func firstPointOfInterest(_ raw: Any?) -> String? {
        guard let points = raw as? [String: String] else { return nil }
        return points
            .compactMap { key, value in Int(key).map { ($0, value) } }
            .sorted { $0.0 < $1.0 }
            .first?.1
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum AerialCatalogError: LocalizedError {
    case unrecognisedManifest

    public var errorDescription: String? {
        switch self {
        case .unrecognisedManifest:
            return "That file is not an Aerial catalogue: expected an assets array or a list of videos."
        }
    }
}

// MARK: - Local folder

public enum LocalVideoLibrary {
    public static let supportedExtensions: Set<String> = ["mp4", "mov", "m4v"]

    /// Every playable file directly in `folder`, sorted by name so the rotation is stable
    /// between launches. Hidden files and subfolders are skipped: a videos folder is flat.
    public static func videos(in folder: URL, fileManager: FileManager = .default) -> [WallpaperVideo] {
        guard let names = try? fileManager.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names
            .filter { name in
                guard !name.hasPrefix("."),
                      supportedExtensions.contains((name as NSString).pathExtension.lowercased())
                else { return false }
                var isDirectory: ObjCBool = false
                let path = folder.appendingPathComponent(name).path
                return fileManager.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { name in
                WallpaperVideo(
                    id: "local:" + name,
                    title: (name as NSString).deletingPathExtension,
                    url: folder.appendingPathComponent(name),
                    source: .local
                )
            }
    }
}
