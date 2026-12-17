import Foundation

/// Which engine paints a scene's background. Depth is the historical default; video is the
/// Aerial/live-video engine, which owns its own surfaces and settings.
public enum SceneBackgroundEngine: String, Codable, Equatable, Sendable {
    case depth
    case video
    /// The Vinyl turntable surface: a room backdrop (or none) with a deck bound to now-playing.
    case vinyl
}

/// A video background a scene names. The catalogue id is the stable key; the URL is the snapshot
/// used when that id is no longer in the current manifest.
public struct SceneVideoBackground: Codable, Equatable, Sendable {
    public var videoID: String
    public var url: URL
    public var title: String
    public var pack: String?
    public var timeOfDay: WallpaperPhase?
    public var source: WallpaperVideo.Source
    /// `nil` keeps the user's current playback rate / rotation instead of overriding it.
    public var playbackRate: Double?
    public var rotation: Int?

    public init(
        videoID: String,
        url: URL,
        title: String,
        pack: String? = nil,
        timeOfDay: WallpaperPhase? = nil,
        source: WallpaperVideo.Source = .aerial,
        playbackRate: Double? = nil,
        rotation: Int? = nil
    ) {
        self.videoID = videoID
        self.url = url
        self.title = title
        self.pack = pack
        self.timeOfDay = timeOfDay
        self.source = source
        self.playbackRate = playbackRate
        self.rotation = rotation
    }
}

/// Whole-Mac Scene Preset unifying a background (Depth pack or Aerial video), phase/time, Layer 1
/// Depth Clock style, bottom-center Music Dock theme, and placed widget IDs — schema-compatible
/// with `wijeti-v5.html`.
public struct WholeMacScenePreset: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var swatchHex: String
    public var packId: String
    public var phaseMode: String
    public var minutes: Int
    public var clock: DepthClockStyle
    public var dockTheme: MusicDockTheme
    public var installedWidgetIDs: [String]
    /// The lock screen half of the scene. Optional so every preset written before the facet
    /// existed still decodes, and so a preset that only themes the desktop stays a valid preset.
    public var lock: LockScreenThemeFacet?
    /// Which engine paints the background. Presets written before this field existed read as
    /// `.depth`, so every built-in and saved pack keeps its current behaviour.
    public var backgroundEngine: SceneBackgroundEngine
    /// Required when `backgroundEngine == .video`; ignored (and dropped on decode) for Depth.
    public var video: SceneVideoBackground?
    /// The Vinyl half: which room, what the deck shows, and how fast it spins.
    /// Optional so every preset written before the surface existed still decodes.
    public var vinyl: VinylSceneConfig?
    /// A hook for future migrations; v1 never rewrites a saved scene.
    public var schemaVersion: Int

    public init(
        id: String,
        name: String,
        swatchHex: String = "#38BDF8",
        packId: String,
        phaseMode: String = "day",
        minutes: Int = 559,
        clock: DepthClockStyle = .default,
        dockTheme: MusicDockTheme = .frostedDark,
        installedWidgetIDs: [String] = [],
        lock: LockScreenThemeFacet? = nil,
        backgroundEngine: SceneBackgroundEngine = .depth,
        video: SceneVideoBackground? = nil,
        vinyl: VinylSceneConfig? = nil,
        schemaVersion: Int = 1
    ) {
        self.id = id
        self.name = name
        self.swatchHex = swatchHex
        self.packId = packId
        self.phaseMode = phaseMode
        self.minutes = minutes
        self.clock = clock
        self.dockTheme = dockTheme
        self.installedWidgetIDs = installedWidgetIDs
        self.lock = lock
        // A video scene with no video cannot be painted; keep it usable as a depth scene.
        // Vinyl needs no asset at all: a missing facet falls back to the default scene.
        if backgroundEngine == .vinyl {
            self.backgroundEngine = .vinyl
            self.vinyl = vinyl ?? VinylSceneConfig()
            self.video = nil
        } else if backgroundEngine == .video, video != nil {
            self.backgroundEngine = .video
            self.video = video
            self.vinyl = nil
        } else {
            self.backgroundEngine = .depth
            self.video = nil
            self.vinyl = nil
        }
        self.schemaVersion = schemaVersion
    }

    // MARK: - Coding

    private enum CodingKeys: String, CodingKey {
        case id, name, swatchHex, packId, phaseMode, minutes, clock, dockTheme
        case installedWidgetIDs, lock, backgroundEngine, video, vinyl, schemaVersion
    }

    /// Tolerant decoding: a scene written before the video facet existed is a depth scene, and a
    /// `video` block without an explicit engine is treated as a video scene.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        swatchHex = try container.decodeIfPresent(String.self, forKey: .swatchHex) ?? "#38BDF8"
        packId = try container.decodeIfPresent(String.self, forKey: .packId)
            ?? DepthWallpaperSettings.defaultPackID
        phaseMode = try container.decodeIfPresent(String.self, forKey: .phaseMode) ?? "day"
        minutes = try container.decodeIfPresent(Int.self, forKey: .minutes) ?? 559
        clock = try container.decodeIfPresent(DepthClockStyle.self, forKey: .clock) ?? .default
        dockTheme = try container.decodeIfPresent(MusicDockTheme.self, forKey: .dockTheme) ?? .frostedDark
        installedWidgetIDs = try container.decodeIfPresent([String].self, forKey: .installedWidgetIDs) ?? []
        lock = try container.decodeIfPresent(LockScreenThemeFacet.self, forKey: .lock)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1

        let decodedVideo = try container.decodeIfPresent(SceneVideoBackground.self, forKey: .video)
        let decodedVinyl = try container.decodeIfPresent(VinylSceneConfig.self, forKey: .vinyl)
        let explicit = try container.decodeIfPresent(String.self, forKey: .backgroundEngine)
            .flatMap(SceneBackgroundEngine.init(rawValue:))
        let engine = explicit ?? (decodedVinyl != nil ? .vinyl : (decodedVideo == nil ? .depth : .video))
        if engine == .vinyl {
            backgroundEngine = .vinyl
            vinyl = decodedVinyl ?? VinylSceneConfig()
            video = nil
        } else if engine == .video, let decodedVideo {
            backgroundEngine = .video
            video = decodedVideo
            vinyl = nil
        } else {
            backgroundEngine = .depth
            video = nil
            vinyl = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(swatchHex, forKey: .swatchHex)
        try container.encode(packId, forKey: .packId)
        try container.encode(phaseMode, forKey: .phaseMode)
        try container.encode(minutes, forKey: .minutes)
        try container.encode(clock, forKey: .clock)
        try container.encode(dockTheme, forKey: .dockTheme)
        try container.encode(installedWidgetIDs, forKey: .installedWidgetIDs)
        try container.encodeIfPresent(lock, forKey: .lock)
        try container.encode(backgroundEngine, forKey: .backgroundEngine)
        try container.encodeIfPresent(video, forKey: .video)
        try container.encodeIfPresent(vinyl, forKey: .vinyl)
        try container.encode(schemaVersion, forKey: .schemaVersion)
    }

    public static let builtIn: [WholeMacScenePreset] = [
        WholeMacScenePreset(
            id: "fuji-919",
            name: "Fuji 9:19 Depth",
            swatchHex: "#38BDF8",
            packId: "fuji-express-depth",
            phaseMode: "day",
            minutes: 559,
            clock: DepthClockStyle(fontFamily: .sfProRounded, fontSizeVw: 24, fontWeight: 600, opacity: 0.52, offsetYPercent: -8, use24Hour: false),
            dockTheme: .frostedDark
        ),
        WholeMacScenePreset(
            id: "window-horizon",
            name: "Window Horizon",
            swatchHex: "#F59E0B",
            packId: "window-horizon-depth",
            phaseMode: "sunset",
            minutes: 1085,
            clock: DepthClockStyle(fontFamily: .sfProRounded, fontSizeVw: 22, fontWeight: 600, opacity: 0.56, offsetYPercent: -10, use24Hour: false),
            dockTheme: .frostedDark
        ),
        WholeMacScenePreset(
            id: "midnight-focus",
            name: "Midnight Focus",
            swatchHex: "#6366F1",
            packId: "fuji-express-depth",
            phaseMode: "night",
            minutes: 1340,
            clock: DepthClockStyle(fontFamily: .sfProDisplay, fontSizeVw: 22, fontWeight: 500, opacity: 0.48, offsetYPercent: -6, use24Hour: true),
            dockTheme: .vinylTurntable
        ),
        WholeMacScenePreset(
            id: "studio-telemetry",
            name: "Studio Telemetry",
            swatchHex: "#38DBAD",
            packId: "window-horizon-depth",
            phaseMode: "day",
            minutes: 615,
            clock: DepthClockStyle(fontFamily: .jetbrainsMono, fontSizeVw: 20, fontWeight: 600, opacity: 0.58, offsetYPercent: -8, use24Hour: true),
            dockTheme: .frostedLight
        ),
        // The three reference looks. Each is the existing engines in one named combination — a
        // pack, a clock, a dock theme and the lock facet — not a new renderer.
        WholeMacScenePreset(
            id: LockSceneArchetype.alpineDepth.rawValue,
            name: LockSceneArchetype.alpineDepth.title,
            swatchHex: "#9DBBD4",
            packId: "fuji-express-depth",
            phaseMode: "day",
            minutes: 437,
            // The giant thin clock sitting on the ridge: wide, light, and nearly opaque.
            clock: DepthClockStyle(fontFamily: .sfProDisplay, fontSizeVw: 30, fontWeight: 300,
                                   autoTint: false, opacity: 0.92, trackingEm: -0.06,
                                   offsetYPercent: 10, use24Hour: false),
            dockTheme: .frostedDark,
            // The pack's widget set: a scene is wallpaper + clock + dock + widgets, so selecting
            // it installs what the look was composed with.
            installedWidgetIDs: ["WeatherNow.widget"],
            lock: LockScreenThemeFacet(
                widgets: [.weather, .music, .battery, .calendar],
                layout: LockScreenLayout(anchorX: 0.2, anchorY: 0.5, scale: 0.9,
                                         spacing: 12, stacksVertically: true),
                cardStyle: .borderless,
                matchesSystemWallpaper: true,
                archetype: .alpineDepth
            )
        ),
        WholeMacScenePreset(
            id: LockSceneArchetype.portalWindow.rawValue,
            name: LockSceneArchetype.portalWindow.title,
            swatchHex: "#E2B27A",
            packId: "window-horizon-depth",
            phaseMode: "sunset",
            minutes: 1120,
            clock: DepthClockStyle(fontFamily: .newYorkSerif, fontSizeVw: 18, fontWeight: 400,
                                   autoTint: false, opacity: 0.34, trackingEm: 0.02,
                                   offsetYPercent: -18, use24Hour: false),
            dockTheme: .frostedDark,
            installedWidgetIDs: ["NowPlaying.widget"],
            lock: LockScreenThemeFacet(
                // The Portal reference shows the track and nothing else; the cards follow the
                // playback into the desktop and the HUD carries the rest.
                widgets: [.music],
                layout: LockScreenLayout(anchorX: 0.5, anchorY: 0.7, scale: 0.9),
                cardStyle: .borderless,
                matchesSystemWallpaper: true,
                archetype: .portalWindow
            )
        ),
        WholeMacScenePreset(
            id: LockSceneArchetype.ambientAlbum.rawValue,
            name: LockSceneArchetype.ambientAlbum.title,
            swatchHex: "#C6D3B8",
            packId: "fuji-express-depth",
            phaseMode: "dusk",
            minutes: 1206,
            clock: DepthClockStyle(fontFamily: .sfProRounded, fontSizeVw: 16, fontWeight: 500,
                                   opacity: 0.42,                                    offsetYPercent: -14, use24Hour: false),
            dockTheme: .vinylTurntable,
            installedWidgetIDs: ["NetworkSpeed.widget"],
            lock: LockScreenThemeFacet(
                // The iPad reference: the album in the middle, the day's lists beside it. The
                // cards carry the weather and the next event; the clock stays out of the way.
                widgets: [.nextEvent, .calendar, .weather],
                layout: LockScreenLayout(anchorX: 0.5, anchorY: 0.72, scale: 0.95, spacing: 14),
                cardStyle: .frosted,
                matchesSystemWallpaper: true,
                archetype: .ambientAlbum
            )
        ),
    ]

    /// Accepts both canonical Swift JSON (`swatchHex`, `clock.fontSizeVw`, `installedWidgetIDs`) and
    /// `wijeti-v5.html` export payloads (`swatch`, `clock.font`/`size`/`opacity: 0...100`/`offsetY`, `installed`).
    public static func decodeFlexible(from data: Data, fallbackName: String = "Imported Scene") throws -> WholeMacScenePreset {
        let obj = try JSONSerialization.jsonObject(with: data)
        guard let dict = obj as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let id = (dict["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "imported-\(Int(Date().timeIntervalSince1970))"
        let name = (dict["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
        let swatch = (dict["swatchHex"] as? String) ?? (dict["swatch"] as? String) ?? "#38BDF8"
        let packId = (dict["packId"] as? String) ?? DepthWallpaperSettings.defaultPackID
        let phaseMode = (dict["phaseMode"] as? String) ?? "day"
        let minutes = (dict["minutes"] as? Int) ?? 559
        let rawDock = (dict["dockTheme"] as? String) ?? MusicDockTheme.frostedDark.rawValue
        let dockTheme = MusicDockTheme(rawValue: rawDock) ?? .frostedDark
        let installed = (dict["installedWidgetIDs"] as? [String]) ?? (dict["installed"] as? [String]) ?? []
        // Tolerant in both directions: an older payload has no facet, and a newer one may carry
        // keys this build does not know — a failed facet import must not lose the desktop half.
        var lockFacet: LockScreenThemeFacet?
        if let lockDict = dict["lock"] as? [String: Any],
           let lockData = try? JSONSerialization.data(withJSONObject: lockDict) {
            lockFacet = try? JSONDecoder().decode(LockScreenThemeFacet.self, from: lockData)
        }

        // A video background travels as one nested object; a build that cannot read it falls back
        // to the depth half rather than failing the whole scene.
        var videoFacet: SceneVideoBackground?
        if let videoDict = dict["video"] as? [String: Any],
           let videoData = try? JSONSerialization.data(withJSONObject: videoDict) {
            videoFacet = try? JSONDecoder().decode(SceneVideoBackground.self, from: videoData)
        }
        var vinylFacet: VinylSceneConfig?
        if let vinylDict = dict["vinyl"] as? [String: Any],
           let vinylData = try? JSONSerialization.data(withJSONObject: vinylDict) {
            vinylFacet = try? JSONDecoder().decode(VinylSceneConfig.self, from: vinylData)
        }
        let rawEngine = (dict["backgroundEngine"] as? String) ?? (dict["engine"] as? String)
        let declaredEngine = rawEngine.flatMap(SceneBackgroundEngine.init(rawValue:))
        let resolvedEngine: SceneBackgroundEngine
        if declaredEngine == .vinyl || (declaredEngine == nil && vinylFacet != nil) {
            resolvedEngine = .vinyl
        } else if declaredEngine == .video, videoFacet != nil {
            resolvedEngine = .video
        } else if declaredEngine == nil, videoFacet != nil {
            resolvedEngine = .video
        } else {
            resolvedEngine = .depth
        }
        let schemaVersion = (dict["schemaVersion"] as? Int) ?? 1

        var style = DepthClockStyle.default
        if let clockObj = dict["clock"] as? [String: Any] {
            if let fontRaw = (clockObj["fontFamily"] as? String) ?? (clockObj["font"] as? String) {
                switch fontRaw.lowercased().replacingOccurrences(of: " ", with: "") {
                case "sfprorounded", "rounded": style.fontFamily = .sfProRounded
                case "sfprodisplay", "display", "system": style.fontFamily = .sfProDisplay
                case "newyorkserif", "newyork", "serif": style.fontFamily = .newYorkSerif
                case "jetbrainsmono", "mono", "sfmono": style.fontFamily = .jetbrainsMono
                case "condensedtall", "condensed": style.fontFamily = .condensedTall
                default: break
                }
            }
            if let size = (clockObj["fontSizeVw"] as? Double) ?? (clockObj["size"] as? Double) {
                style.fontSizeVw = size
            }
            if let weight = (clockObj["fontWeight"] as? Int) ?? (clockObj["weight"] as? Int) {
                style.fontWeight = weight
            }
            if let op = clockObj["opacity"] as? Double {
                style.opacity = op > 1.0 ? op / 100.0 : op
            }
            if let oy = (clockObj["offsetYPercent"] as? Double) ?? (clockObj["offsetY"] as? Double) {
                style.offsetYPercent = oy
            }
            if let autoTint = clockObj["autoTint"] as? Bool { style.autoTint = autoTint }
            if let use24 = (clockObj["use24Hour"] as? Bool) ?? (clockObj["use24h"] as? Bool) { style.use24Hour = use24 }
            if let color = (clockObj["colorHex"] as? String) ?? (clockObj["color"] as? String) { style.colorHex = color }
            // Letter-spacing is part of the look (a wide thin clock versus a tight monospaced one),
            // and both payload shapes are in the wild: a number, or a `-0.04em` string.
            if let tracking = (clockObj["trackingEm"] as? Double) ?? Self.emValue(clockObj["tracking"]) {
                style.trackingEm = tracking
            }
            if let occlusion = clockObj["depthOcclusionEnabled"] as? Bool {
                style.depthOcclusionEnabled = occlusion
            }
            if let strength = clockObj["depthOcclusionStrength"] as? Double {
                style.depthOcclusionStrength = strength
            }
        }

        return WholeMacScenePreset(
            id: id,
            name: name,
            swatchHex: swatch,
            packId: packId,
            phaseMode: phaseMode,
            minutes: minutes,
            clock: style,
            dockTheme: dockTheme,
            installedWidgetIDs: installed,
            lock: lockFacet,
            backgroundEngine: resolvedEngine,
            video: resolvedEngine == .video ? videoFacet : nil,
            vinyl: resolvedEngine == .vinyl ? (vinylFacet ?? VinylSceneConfig()) : nil,
            schemaVersion: schemaVersion
        )
    }

    /// Exports web-prototype-compatible JSON for seamless sharing between `Wijeti.app` and `wijeti-v5.html`.
    public func exportWebCompatibleJSON() throws -> Data {
        let fontKey: String
        switch clock.fontFamily {
        case .sfProRounded: fontKey = "rounded"
        case .sfProDisplay: fontKey = "display"
        case .newYorkSerif: fontKey = "serif"
        case .jetbrainsMono: fontKey = "mono"
        case .condensedTall: fontKey = "condensed"
        }
        var payload: [String: Any] = [
            "id": id,
            "name": name,
            "swatch": swatchHex,
            "packId": packId,
            "phaseMode": phaseMode,
            "minutes": minutes,
            "dockTheme": dockTheme.rawValue,
            "installed": installedWidgetIDs,
            "clock": [
                "font": fontKey,
                "size": clock.fontSizeVw,
                "weight": clock.fontWeight,
                "opacity": Int((clock.opacity * 100).rounded()),
                "offsetY": clock.offsetYPercent,
                "autoTint": clock.autoTint,
                "color": clock.colorHex,
                "use24h": clock.use24Hour,
                "trackingEm": clock.trackingEm,
                "depthOcclusionEnabled": clock.depthOcclusionEnabled,
                "depthOcclusionStrength": clock.depthOcclusionStrength,
            ],
        ]
        payload["backgroundEngine"] = backgroundEngine.rawValue
        payload["schemaVersion"] = schemaVersion
        if let video {
            var videoPayload: [String: Any] = [
                "videoID": video.videoID,
                "url": video.url.absoluteString,
                "title": video.title,
                "source": video.source.rawValue,
            ]
            if let pack = video.pack { videoPayload["pack"] = pack }
            if let phase = video.timeOfDay { videoPayload["timeOfDay"] = phase.rawValue }
            if let rate = video.playbackRate { videoPayload["playbackRate"] = rate }
            if let rotation = video.rotation { videoPayload["rotation"] = rotation }
            payload["video"] = videoPayload
        }
        if let vinyl {
            let vinylPayload: [String: Any] = [
                "variant": vinyl.variant.rawValue,
                "hideBackground": vinyl.hideBackground,
                "showAlbumStand": vinyl.showAlbumStand,
                "showNowPlayingStrip": vinyl.showNowPlayingStrip,
                "rpm": vinyl.rpm,
                "turntableScale": vinyl.turntableScale,
            ]
            payload["vinyl"] = vinylPayload
        }
        return try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
    }

    /// `"-0.04em"` → `-0.04`; a bare number is accepted too. Anything else is ignored rather than
    /// silently becoming zero tracking.
    static func emValue(_ raw: Any?) -> Double? {
        if let number = raw as? Double { return number }
        guard let text = raw as? String else { return nil }
        let stripped = text.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "em", with: "")
        return Double(stripped)
    }
}

/// Persists user-saved Whole-Mac Scene Presets to `ScenePresets.json` alongside built-ins.
public final class WholeMacScenePresetStore {
    public static let fileName = "ScenePresets.json"
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func loadCustom() -> [WholeMacScenePreset] {
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([WholeMacScenePreset].self, from: data)
        else { return [] }
        let builtInIDs = Set(WholeMacScenePreset.builtIn.map(\.id))
        return list.filter { !builtInIDs.contains($0.id) }
    }

    public func allPresets() -> [WholeMacScenePreset] {
        WholeMacScenePreset.builtIn + loadCustom()
    }

    public func saveCustom(_ preset: WholeMacScenePreset) throws {
        var list = loadCustom()
        if let idx = list.firstIndex(where: { $0.id == preset.id }) {
            list[idx] = preset
        } else {
            list.append(preset)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(list)
        try data.write(to: url, options: .atomic)
    }

    public func deleteCustom(id: String) throws {
        let list = loadCustom().filter { $0.id != id }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(list)
        try data.write(to: url, options: .atomic)
    }
}
