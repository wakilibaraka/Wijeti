import CoreGraphics
import Foundation

/// The four canonical phases of a time-layered depth wallpaper scene.
public enum DepthPhaseKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case sunrise
    case day
    case sunset
    case night

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sunrise: return "Sunrise"
        case .day: return "Day"
        case .sunset: return "Sunset"
        case .night: return "Night"
        }
    }

    public var defaultStartTime: String {
        switch self {
        case .sunrise: return "05:30"
        case .day: return "08:30"
        case .sunset: return "17:00"
        case .night: return "20:00"
        }
    }

    public var defaultStartMinutes: Int {
        Self.parseMinutes(defaultStartTime) ?? 0
    }

    public var defaultClockTint: String {
        switch self {
        case .sunrise: return "#FFE6D5"
        case .day: return "#D9EEFF"
        case .sunset: return "#FFD2B8"
        case .night: return "#B8D0EB"
        }
    }

    public init(solarPhase: WallpaperPhase) {
        switch solarPhase {
        case .dawn: self = .sunrise
        case .day: self = .day
        case .golden, .dusk: self = .sunset
        case .night: self = .night
        }
    }

    public static func parseMinutes(_ hhmm: String) -> Int? {
        let parts = hhmm.split(separator: ":")
        guard parts.count == 2,
              let hour = Int(parts[0]),
              let minute = Int(parts[1]),
              (0..<24).contains(hour),
              (0..<60).contains(minute)
        else { return nil }
        return hour * 60 + minute
    }
}

/// Font presets for the Layer 1 Depth Clock.
public enum DepthClockFont: String, Codable, CaseIterable, Identifiable, Sendable {
    case sfProRounded = "SF Pro Rounded"
    case sfProDisplay = "SF Pro Display"
    case newYorkSerif = "New York Serif"
    case jetbrainsMono = "JetBrains Mono"
    case condensedTall = "Condensed Tall"

    public var id: String { rawValue }
    public var title: String { rawValue }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if let exact = DepthClockFont(rawValue: raw) {
            self = exact
            return
        }
        switch raw.lowercased().replacingOccurrences(of: " ", with: "") {
        case "sfprorounded", "rounded": self = .sfProRounded
        case "sfprodisplay", "display", "system": self = .sfProDisplay
        case "newyorkserif", "newyork", "serif": self = .newYorkSerif
        case "jetbrainsmono", "mono", "sfmono": self = .jetbrainsMono
        case "condensedtall", "condensed": self = .condensedTall
        default: self = .sfProRounded
        }
    }
}

/// Visual styling and depth-occlusion settings for the oversized Layer 1 clock.
public struct DepthClockStyle: Codable, Equatable, Sendable {
    public var fontFamily: DepthClockFont
    /// Display-width percentage (`12...32`).
    public var fontSizeVw: Double
    /// Numeric font weight (`300...800`).
    public var fontWeight: Int
    public var colorHex: String
    public var autoTint: Bool
    public var opacity: Double
    /// Letter-spacing in em units (for example `-0.04`).
    public var trackingEm: Double
    /// Vertical offset percentage from upper-center sky anchor (`-25...25`).
    public var offsetYPercent: Double
    public var use24Hour: Bool
    public var depthOcclusionEnabled: Bool
    /// `0...1` multiplier on the Layer 2 foreground subject mask.
    public var depthOcclusionStrength: Double

    public static let `default` = DepthClockStyle()

    public init(
        fontFamily: DepthClockFont = .sfProRounded,
        fontSizeVw: Double = 24,
        fontWeight: Int = 600,
        colorHex: String = "#FFFFFF",
        autoTint: Bool = true,
        opacity: Double = 0.52,
        trackingEm: Double = -0.04,
        offsetYPercent: Double = -8,
        use24Hour: Bool = false,
        depthOcclusionEnabled: Bool = true,
        depthOcclusionStrength: Double = 1.0
    ) {
        self.fontFamily = fontFamily
        self.fontSizeVw = fontSizeVw
        self.fontWeight = fontWeight
        self.colorHex = colorHex
        self.autoTint = autoTint
        self.opacity = opacity
        self.trackingEm = trackingEm
        self.offsetYPercent = offsetYPercent
        self.use24Hour = use24Hour
        self.depthOcclusionEnabled = depthOcclusionEnabled
        self.depthOcclusionStrength = depthOcclusionStrength
    }

    private enum CodingKeys: String, CodingKey {
        case fontFamily, fontSizeVw, fontWeight, color, colorHex, autoTint, opacity
        case tracking, trackingEm, offsetY, offsetYPercent, use24Hour
        case depthOcclusionEnabled, depthOcclusionStrength
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fontFamily = try c.decodeIfPresent(DepthClockFont.self, forKey: .fontFamily) ?? .sfProRounded
        fontSizeVw = try c.decodeIfPresent(Double.self, forKey: .fontSizeVw) ?? 24
        fontWeight = try c.decodeIfPresent(Int.self, forKey: .fontWeight) ?? 600
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
            ?? (try c.decodeIfPresent(String.self, forKey: .color))
            ?? "#FFFFFF"
        autoTint = try c.decodeIfPresent(Bool.self, forKey: .autoTint) ?? true
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.52
        if let em = try c.decodeIfPresent(Double.self, forKey: .trackingEm) {
            trackingEm = em
        } else if let rawTracking = try c.decodeIfPresent(String.self, forKey: .tracking) {
            trackingEm = Double(rawTracking.replacingOccurrences(of: "em", with: "")) ?? -0.04
        } else {
            trackingEm = -0.04
        }
        if let offset = try c.decodeIfPresent(Double.self, forKey: .offsetYPercent) {
            offsetYPercent = offset
        } else if let rawOffset = try c.decodeIfPresent(String.self, forKey: .offsetY) {
            offsetYPercent = Double(rawOffset.replacingOccurrences(of: "%", with: "")) ?? -8
        } else {
            offsetYPercent = -8
        }
        use24Hour = try c.decodeIfPresent(Bool.self, forKey: .use24Hour) ?? false
        depthOcclusionEnabled = try c.decodeIfPresent(Bool.self, forKey: .depthOcclusionEnabled) ?? true
        depthOcclusionStrength = try c.decodeIfPresent(Double.self, forKey: .depthOcclusionStrength) ?? 1.0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(fontFamily, forKey: .fontFamily)
        try c.encode(fontSizeVw, forKey: .fontSizeVw)
        try c.encode(fontWeight, forKey: .fontWeight)
        try c.encode(colorHex, forKey: .colorHex)
        try c.encode(autoTint, forKey: .autoTint)
        try c.encode(opacity, forKey: .opacity)
        try c.encode(trackingEm, forKey: .trackingEm)
        try c.encode(offsetYPercent, forKey: .offsetYPercent)
        try c.encode(use24Hour, forKey: .use24Hour)
        try c.encode(depthOcclusionEnabled, forKey: .depthOcclusionEnabled)
        try c.encode(depthOcclusionStrength, forKey: .depthOcclusionStrength)
    }

    public var clampedFontSizeVw: Double { min(max(fontSizeVw, 12), 32) }

    /// The band the painted clock occupies, in the same points the native card layout uses.
    ///
    /// Mirrors `DepthClockCanvasView`: the text is centred, its top edge is 14% of the canvas
    /// down plus the offset, and its width is roughly five glyphs at the display-width font size.
    /// Returns the whole canvas width for very large type so the layout never tries to squeeze a
    /// card beside a clock that already spans the screen.
    public func clockExclusion(in canvas: NativeWidgetSize) -> NativeWidgetExclusion {
        let font = canvas.width * clampedFontSizeVw / 100
        let top = max(24, canvas.height * 0.14 + canvas.height * clampedOffsetYPercent / 100)
        let textWidth = min(canvas.width, font * 3.6)
        return NativeWidgetExclusion(
            x: max(0, (canvas.width - textWidth) / 2),
            y: max(0, top - 8),
            width: textWidth,
            height: font * 1.25 + 16
        )
    }
    public var clampedFontWeight: Int { min(max(fontWeight, 300), 800) }
    public var clampedOpacity: Double { min(max(opacity, 0.2), 1.0) }
    public var clampedOffsetYPercent: Double { min(max(offsetYPercent, -25), 25) }
    public var clampedOcclusionStrength: Double {
        depthOcclusionEnabled ? min(max(depthOcclusionStrength, 0), 1) : 0
    }
}

/// One time-of-day phase inside a 4-layer depth scene pack.
public struct DepthScenePhase: Codable, Equatable, Identifiable, Sendable {
    public var phase: DepthPhaseKind
    public var startTime: String
    public var baseUrl: String
    public var foregroundMaskUrl: String?
    public var clockTint: String?

    public var id: String { phase.rawValue }

    public init(
        phase: DepthPhaseKind,
        startTime: String? = nil,
        baseUrl: String,
        foregroundMaskUrl: String? = nil,
        clockTint: String? = nil
    ) {
        self.phase = phase
        self.startTime = startTime ?? phase.defaultStartTime
        self.baseUrl = baseUrl
        self.foregroundMaskUrl = foregroundMaskUrl
        self.clockTint = clockTint ?? phase.defaultClockTint
    }

    public var startMinutes: Int {
        DepthPhaseKind.parseMinutes(startTime) ?? phase.defaultStartMinutes
    }
}

/// A built-in or user-imported 4-layer depth scene pack.
public struct DepthScenePack: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var category: String
    public var depthEnabled: Bool
    public var preview: String?
    public var clockStyle: DepthClockStyle
    public var phases: [DepthScenePhase]
    public var isCustom: Bool

    public init(
        id: String,
        name: String,
        category: String = "Depth & Time Scenes",
        depthEnabled: Bool = true,
        preview: String? = nil,
        clockStyle: DepthClockStyle = .default,
        phases: [DepthScenePhase],
        isCustom: Bool = false
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.depthEnabled = depthEnabled
        self.preview = preview
        self.clockStyle = clockStyle
        self.phases = phases
        self.isCustom = isCustom
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, title, category, depthEnabled, preview, clockStyle, phases, isCustom
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name)
            ?? (try c.decodeIfPresent(String.self, forKey: .title))
            ?? id
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "Depth & Time Scenes"
        depthEnabled = try c.decodeIfPresent(Bool.self, forKey: .depthEnabled) ?? true
        preview = try c.decodeIfPresent(String.self, forKey: .preview)
        clockStyle = try c.decodeIfPresent(DepthClockStyle.self, forKey: .clockStyle) ?? .default
        phases = try c.decodeIfPresent([DepthScenePhase].self, forKey: .phases) ?? []
        isCustom = try c.decodeIfPresent(Bool.self, forKey: .isCustom) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(category, forKey: .category)
        try c.encode(depthEnabled, forKey: .depthEnabled)
        try c.encodeIfPresent(preview, forKey: .preview)
        try c.encode(clockStyle, forKey: .clockStyle)
        try c.encode(phases, forKey: .phases)
        try c.encode(isCustom, forKey: .isCustom)
    }

    /// Phases sorted by their `startTime` in minutes from midnight.
    public var sortedPhases: [DepthScenePhase] {
        phases.sorted { $0.startMinutes < $1.startMinutes }
    }

    /// Picks the active phase from an explicit override, a time scrubber, solar altitude, or clock.
    public func resolvedPhase(
        at date: Date = Date(),
        overridePhase: DepthPhaseKind? = nil,
        overrideMinutes: Int? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        calendar: Calendar = .current
    ) -> DepthScenePhase? {
        guard !phases.isEmpty else { return nil }
        if let overridePhase, let exact = phases.first(where: { $0.phase == overridePhase }) {
            return exact
        }
        if let overrideMinutes {
            return phase(forMinutes: ((overrideMinutes % 1440) + 1440) % 1440)
        }
        if let latitude, let longitude {
            let mapped = DepthPhaseKind(solarPhase: SolarClock.phase(at: date, latitude: latitude, longitude: longitude))
            if let exact = phases.first(where: { $0.phase == mapped }) {
                return exact
            }
        }
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        return phase(forMinutes: minutes)
    }

    public func phase(forMinutes minutes: Int) -> DepthScenePhase? {
        let ordered = sortedPhases
        guard !ordered.isEmpty else { return nil }
        let m = ((minutes % 1440) + 1440) % 1440
        // Before the first transition of the day (e.g. 02:00 before 05:30 sunrise),
        // the previous night phase remains active.
        return ordered.last(where: { $0.startMinutes <= m }) ?? ordered.last
    }

    /// Next wall-clock instant when the active phase changes.
    public func nextTransitionDate(
        after date: Date,
        latitude: Double? = nil,
        longitude: Double? = nil,
        calendar: Calendar = .current
    ) -> Date? {
        guard phases.count > 1 else { return nil }
        if let latitude, let longitude {
            return SolarClock.nextBoundary(after: date, latitude: latitude, longitude: longitude)
        }
        let ordered = sortedPhases
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let nowMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let startOfDay = calendar.startOfDay(for: date)
        if let nextToday = ordered.first(where: { $0.startMinutes > nowMinutes }) {
            let m = min(max(nextToday.startMinutes, 0), 23 * 60 + 59)
            return calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: startOfDay)
        }
        guard let first = ordered.first,
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfDay) else { return nil }
        let m = min(max(first.startMinutes, 0), 23 * 60 + 59)
        return calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: tomorrow)
    }
}

/// Decodes `catalog/wallpapers.json`, tolerating non-depth packs in the same manifest.
public struct DepthWallpaperCatalogDocument: Codable, Sendable {
    public var version: Int
    public var packs: [DepthScenePack]

    private struct RawCatalog: Decodable {
        var version: Int?
        var packs: [RawPack]?
    }

    private struct RawPack: Decodable {
        var id: String
        var name: String?
        var title: String?
        var kind: String?
        var category: String?
        var depthEnabled: Bool?
        var preview: String?
        var clockStyle: DepthClockStyle?
        var phases: [DepthScenePhase]?
    }

    public static func decodeDepthPacks(from data: Data) throws -> [DepthScenePack] {
        let raw = try JSONDecoder().decode(RawCatalog.self, from: data)
        return (raw.packs ?? []).compactMap { entry in
            let phases = entry.phases ?? []
            guard entry.kind == "depth-scene" || !phases.isEmpty else { return nil }
            return DepthScenePack(
                id: entry.id,
                name: entry.name ?? entry.title ?? entry.id,
                category: entry.category ?? "Depth & Time Scenes",
                depthEnabled: entry.depthEnabled ?? true,
                preview: entry.preview,
                clockStyle: entry.clockStyle ?? .default,
                phases: phases,
                isCustom: false
            )
        }
    }
}

public enum MusicDockTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case frostedDark = "frosted-dark"
    case frostedLight = "frosted-light"
    case vinylTurntable = "vinyl-turntable"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .frostedDark: return "Frosted Dark"
        case .frostedLight: return "Frosted Light"
        case .vinylTurntable: return "Vinyl Turntable"
        }
    }
}

public enum MusicDockIdleBehavior: String, Codable, CaseIterable, Identifiable, Sendable {
    case autoHide = "auto-hide"
    case minimalIdle = "minimal-idle"
    case keepLastTrack = "keep-last-track"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .autoHide: return "Auto-hide when idle"
        case .minimalIdle: return "Minimal idle card"
        case .keepLastTrack: return "Keep last track"
        }
    }
}

public enum CompanionDisplayPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case mainOnly = "main-only"
    case allDisplays = "all-displays"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mainOnly: return "Main display only"
        case .allDisplays: return "All displays"
        }
    }
}

/// Settings for the Layer 3 modules. Positions, sizes and lock state live in the shared widget
/// layout store; these are the per-module switches and music styling.
public struct DepthCompanionSettings: Codable, Equatable, Sendable {
    public var modules: DepthModuleSwitches
    public var musicDockTheme: MusicDockTheme
    public var musicDockIdleBehavior: MusicDockIdleBehavior
    /// A locked music module keeps its saved frame. Off by default: bottom-centre is only the
    /// starting position, not a pin that blocks dragging.
    public var musicDockLocked: Bool
    /// Legacy saved anchor, read only to migrate an older unpinned dock into module geometry.
    public var musicDockCustomPosition: CGPoint?
    public var previewMusicDockWhenIdle: Bool
    public var displayPolicy: CompanionDisplayPolicy

    /// Legacy switch kept for callers and old scene files. It now controls the Date and Weather
    /// modules together; the inspector exposes each one on its own.
    public var showTopCenterPill: Bool {
        get { modules.date || modules.weather }
        set { modules.date = newValue; modules.weather = newValue }
    }
    public var showBatteryWidget: Bool {
        get { modules.battery }
        set { modules.battery = newValue }
    }
    public var showCalendarWidget: Bool {
        get { modules.calendar }
        set { modules.calendar = newValue }
    }
    public var showMusicDock: Bool {
        get { modules.music }
        set { modules.music = newValue }
    }
    /// Kept for source compatibility. A legacy "pinned" value is not promoted into a lock, so
    /// users who had the default pin can drag the dock after upgrading.
    public var musicDockPinnedToReference: Bool {
        get { musicDockLocked }
        set { musicDockLocked = newValue }
    }

    public init(
        showTopCenterPill: Bool = true,
        showBatteryWidget: Bool = true,
        showCalendarWidget: Bool = true,
        showMusicDock: Bool = false,
        musicDockTheme: MusicDockTheme = .frostedDark,
        musicDockIdleBehavior: MusicDockIdleBehavior = .autoHide,
        musicDockPinnedToReference: Bool = false,
        musicDockCustomPosition: CGPoint? = nil,
        previewMusicDockWhenIdle: Bool = false,
        displayPolicy: CompanionDisplayPolicy = .mainOnly
    ) {
        self.modules = DepthModuleSwitches(
            clock: true,
            date: showTopCenterPill,
            weather: showTopCenterPill,
            battery: showBatteryWidget,
            calendar: showCalendarWidget,
            music: showMusicDock
        )
        self.musicDockTheme = musicDockTheme
        self.musicDockIdleBehavior = musicDockIdleBehavior
        self.musicDockLocked = musicDockPinnedToReference
        self.musicDockCustomPosition = musicDockCustomPosition
        self.previewMusicDockWhenIdle = previewMusicDockWhenIdle
        self.displayPolicy = displayPolicy
    }

    private enum CodingKeys: String, CodingKey {
        case modules, showTopCenterPill, showBatteryWidget, showCalendarWidget, showMusicDock
        case musicDockTheme, musicDockIdleBehavior, musicDockLocked, musicDockPinnedToReference
        case musicDockCustomPosition, previewMusicDockWhenIdle, displayPolicy
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let pill = try c.decodeIfPresent(Bool.self, forKey: .showTopCenterPill) ?? true
        let battery = try c.decodeIfPresent(Bool.self, forKey: .showBatteryWidget) ?? true
        let calendar = try c.decodeIfPresent(Bool.self, forKey: .showCalendarWidget) ?? true
        // Music is off when the key is absent, and stays on for users who explicitly saved it on.
        let music = try c.decodeIfPresent(Bool.self, forKey: .showMusicDock) ?? false
        modules = try c.decodeIfPresent(DepthModuleSwitches.self, forKey: .modules)
            ?? DepthModuleSwitches(clock: true, date: pill, weather: pill,
                                   battery: battery, calendar: calendar, music: music)
        musicDockTheme = try c.decodeIfPresent(MusicDockTheme.self, forKey: .musicDockTheme) ?? .frostedDark
        musicDockIdleBehavior = try c.decodeIfPresent(MusicDockIdleBehavior.self, forKey: .musicDockIdleBehavior) ?? .autoHide
        musicDockLocked = try c.decodeIfPresent(Bool.self, forKey: .musicDockLocked) ?? false
        // CGPoint normally encodes as [x, y]; older hand-written files may use {"x":…,"y":…}.
        if let point = try? c.decodeIfPresent(CGPoint.self, forKey: .musicDockCustomPosition) {
            musicDockCustomPosition = point
        } else if let dict = try? c.decodeIfPresent([String: Double].self, forKey: .musicDockCustomPosition),
                  let x = dict["x"], let y = dict["y"] {
            musicDockCustomPosition = CGPoint(x: x, y: y)
        } else {
            musicDockCustomPosition = nil
        }
        previewMusicDockWhenIdle = try c.decodeIfPresent(Bool.self, forKey: .previewMusicDockWhenIdle) ?? false
        displayPolicy = try c.decodeIfPresent(CompanionDisplayPolicy.self, forKey: .displayPolicy) ?? .mainOnly
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(modules, forKey: .modules)
        try c.encode(modules.date || modules.weather, forKey: .showTopCenterPill)
        try c.encode(modules.battery, forKey: .showBatteryWidget)
        try c.encode(modules.calendar, forKey: .showCalendarWidget)
        try c.encode(modules.music, forKey: .showMusicDock)
        try c.encode(musicDockTheme, forKey: .musicDockTheme)
        try c.encode(musicDockIdleBehavior, forKey: .musicDockIdleBehavior)
        try c.encode(musicDockLocked, forKey: .musicDockLocked)
        try c.encodeIfPresent(musicDockCustomPosition, forKey: .musicDockCustomPosition)
        try c.encode(previewMusicDockWhenIdle, forKey: .previewMusicDockWhenIdle)
        try c.encode(displayPolicy, forKey: .displayPolicy)
    }
}

/// Persisted configuration for Wijeti's 4-layer Depth Wallpaper & Companion Engine.
public struct DepthWallpaperSettings: Codable, Equatable, Sendable {
    public static let defaultPackID = "fuji-express-depth"

    public var isEnabled: Bool
    public var activePackID: String
    /// Per-display scene override (`displayUUID -> packID`). Displays absent here use `activePackID`.
    /// Honoured in the `.independent` arrangement; the shared arrangements use one scene everywhere.
    public var displaySceneAssignments: [String: String]
    public private(set) var displayPresets: [String: WholeMacScenePreset] = [:]
    public var locallyEnabledDisplays: Set<String> = []
    /// How the scene spans connected displays. Depth used to have no answer to this, so the
    /// Displays picker wrote the video settings and changed nothing on screen.
    public var arrangement: DisplayArrangement
    public var phaseOverride: DepthPhaseKind?
    /// Manual 24h scrubber minutes (`0...1439`). `nil` follows the live clock or sun.
    public var scrubberMinutes: Int?
    public var clockStyle: DepthClockStyle
    public var companions: DepthCompanionSettings
    public var latitude: Double?
    public var longitude: Double?
    public var customPacks: [DepthScenePack]

    public init(
        isEnabled: Bool = false,
        activePackID: String = DepthWallpaperSettings.defaultPackID,
        displaySceneAssignments: [String: String] = [:],
        arrangement: DisplayArrangement = .independent,
        phaseOverride: DepthPhaseKind? = nil,
        scrubberMinutes: Int? = nil,
        clockStyle: DepthClockStyle = .default,
        companions: DepthCompanionSettings = DepthCompanionSettings(),
        latitude: Double? = nil,
        longitude: Double? = nil,
        customPacks: [DepthScenePack] = []
    ) {
        self.isEnabled = isEnabled
        self.activePackID = activePackID
        self.displaySceneAssignments = displaySceneAssignments
        self.arrangement = arrangement
        self.phaseOverride = phaseOverride
        self.scrubberMinutes = scrubberMinutes
        self.clockStyle = clockStyle
        self.companions = companions
        self.latitude = latitude
        self.longitude = longitude
        self.customPacks = customPacks
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, activePackID, displaySceneAssignments, arrangement, phaseOverride
        case scrubberMinutes, clockStyle, companions, latitude, longitude, customPacks, displayPresets, locallyEnabledDisplays
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        activePackID = try c.decodeIfPresent(String.self, forKey: .activePackID) ?? Self.defaultPackID
        displaySceneAssignments = try c.decodeIfPresent([String: String].self, forKey: .displaySceneAssignments) ?? [:]
        displayPresets = try c.decodeIfPresent([String: WholeMacScenePreset].self, forKey: .displayPresets) ?? [:]
        locallyEnabledDisplays = try c.decodeIfPresent(Set<String>.self, forKey: .locallyEnabledDisplays) ?? []
        // Decoded as a string first: `decodeIfPresent` only tolerates a *missing* key, and an
        // unknown name in a hand-edited file must not cost the whole settings file.
        arrangement = (try c.decodeIfPresent(String.self, forKey: .arrangement))
            .flatMap(DisplayArrangement.init(rawValue:)) ?? .independent
        phaseOverride = (try c.decodeIfPresent(String.self, forKey: .phaseOverride))
            .flatMap(DepthPhaseKind.init(rawValue:))
        scrubberMinutes = try c.decodeIfPresent(Int.self, forKey: .scrubberMinutes)
        clockStyle = try c.decodeIfPresent(DepthClockStyle.self, forKey: .clockStyle) ?? .default
        companions = try c.decodeIfPresent(DepthCompanionSettings.self, forKey: .companions) ?? DepthCompanionSettings()
        latitude = try c.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try c.decodeIfPresent(Double.self, forKey: .longitude)
        customPacks = try c.decodeIfPresent([DepthScenePack].self, forKey: .customPacks) ?? []
    }

    public var hasActiveDisplays: Bool {
        isEnabled || (arrangement == .independent && !locallyEnabledDisplays.isEmpty)
    }

    public func preset(forDisplayUUID uuid: String) -> WholeMacScenePreset? {
        arrangement == .independent ? displayPresets[uuid] : nil
    }

    public func isEnabled(onDisplay uuid: String) -> Bool {
        isEnabled || (arrangement == .independent && locallyEnabledDisplays.contains(uuid))
    }

    public static func formattedClockTime(minutes: Int, use24Hour: Bool) -> String {
        let m = ((minutes % 1440) + 1440) % 1440
        let hour = m / 60
        let minute = m % 60
        if use24Hour {
            return String(format: "%02d:%02d", hour, minute)
        }
        let h12 = hour % 12 == 0 ? 12 : hour % 12
        return String(format: "%d:%02d", h12, minute)
    }

    public mutating func apply(_ preset: WholeMacScenePreset, toDisplay uuid: String) {
        displaySceneAssignments.removeValue(forKey: uuid)
        displayPresets[uuid] = preset
        locallyEnabledDisplays.insert(uuid)
    }

    public mutating func clearPreset(forDisplay uuid: String) {
        displayPresets.removeValue(forKey: uuid)
        locallyEnabledDisplays.remove(uuid)
    }

    /// Which scene a display shows.
    ///
    /// Only `.independent` honours per-display assignments: cloned, mirrored and spanned are one
    /// picture across the whole desktop, so a different scene on one screen would break the seam
    /// the arrangement exists to create.
    public func packID(forDisplayUUID uuid: String, arrangement: DisplayArrangement? = nil) -> String {
        switch arrangement ?? self.arrangement {
        case .independent:
            return displaySceneAssignments[uuid] ?? displayPresets[uuid]?.packId ?? activePackID
        case .cloned, .mirrored, .spanned:
            return activePackID
        }
    }
}

public final class DepthWallpaperSettingsStore {
    private let url: URL
    private let lock = NSRecursiveLock()

    public init(url: URL) {
        self.url = url
    }

    public var fileURL: URL { url }

    public func load() -> DepthWallpaperSettings {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url) else { return DepthWallpaperSettings() }
        return (try? JSONDecoder().decode(DepthWallpaperSettings.self, from: data)) ?? DepthWallpaperSettings()
    }

    public func save(_ settings: DepthWallpaperSettings) throws {
        lock.lock(); defer { lock.unlock() }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
    }
}

/// Copies imported user photos and generated foreground masks into `settingsDirectory/DepthPacks/<id>/`
/// so moving or deleting the source files never breaks an active depth wallpaper.
public final class DepthCustomPackStore {
    public enum StoreError: LocalizedError, Equatable {
        case invalidPackID(String)

        public var errorDescription: String? {
            switch self {
            case .invalidPackID(let id):
                return "Invalid depth pack identifier: \(id)"
            }
        }
    }

    public let root: URL
    private let fileManager = FileManager.default

    public init(root: URL) {
        self.root = root
    }

    public static func standard(settingsDirectory: URL) -> DepthCustomPackStore {
        DepthCustomPackStore(root: settingsDirectory.appendingPathComponent("DepthPacks", isDirectory: true))
    }

    public func directory(forPackID id: String) -> URL {
        let safe = id
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: "\0", with: "")
        let bounded = (safe.isEmpty || safe == "." || safe == "..") ? "_" : safe
        return root.appendingPathComponent(bounded, isDirectory: true)
    }

    public func validatedDirectory(forPackID id: String) throws -> URL {
        guard !id.isEmpty,
              id != ".",
              id != "..",
              !id.contains("/"),
              !id.contains("\\"),
              !id.contains("\0") else {
            throw StoreError.invalidPackID(id)
        }
        let candidate = root.appendingPathComponent(id, isDirectory: true)
        let rootPrefix = root.canonicalPathURL.path
        let prefix = rootPrefix.hasSuffix("/") ? rootPrefix : rootPrefix + "/"
        guard candidate.canonicalPathURL.path.hasPrefix(prefix) else {
            throw StoreError.invalidPackID(id)
        }
        return candidate
    }

    public func saveCustomPack(
        id: String,
        name: String,
        phases: [(phase: DepthPhaseKind, baseSource: URL, maskSource: URL?)]
    ) throws -> DepthScenePack {
        let dir = try validatedDirectory(forPackID: id)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

        var storedPhases: [DepthScenePhase] = []
        for entry in phases {
            let ext = entry.baseSource.pathExtension.isEmpty ? "jpg" : entry.baseSource.pathExtension
            let baseDest = dir.appendingPathComponent("\(entry.phase.rawValue)-base.\(ext)")
            try copyReplacing(from: entry.baseSource, to: baseDest)

            var maskPath: String?
            if let maskSource = entry.maskSource, fileManager.fileExists(atPath: maskSource.path) {
                let maskDest = dir.appendingPathComponent("\(entry.phase.rawValue)-mask.png")
                try copyReplacing(from: maskSource, to: maskDest)
                maskPath = maskDest.path
            }

            storedPhases.append(DepthScenePhase(
                phase: entry.phase,
                startTime: entry.phase.defaultStartTime,
                baseUrl: baseDest.path,
                foregroundMaskUrl: maskPath,
                clockTint: entry.phase.defaultClockTint
            ))
        }

        return DepthScenePack(
            id: id,
            name: name,
            category: "Custom Depth Scenes",
            depthEnabled: true,
            preview: storedPhases.first?.baseUrl,
            clockStyle: .default,
            phases: storedPhases,
            isCustom: true
        )
    }

    public func deletePack(id: String) {
        guard let dir = try? validatedDirectory(forPackID: id) else { return }
        try? fileManager.removeItem(at: dir)
    }

    private func copyReplacing(from source: URL, to destination: URL) throws {
        if source.canonicalPathURL == destination.canonicalPathURL { return }
        let temp = destination.deletingLastPathComponent()
            .appendingPathComponent(".tmp-\(UUID().uuidString)-\(destination.lastPathComponent)")
        var moved = false
        defer {
            if !moved {
                try? fileManager.removeItem(at: temp)
            }
        }
        try fileManager.copyItem(at: source, to: temp)
        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: temp)
            moved = true
        } else {
            try fileManager.moveItem(at: temp, to: destination)
            moved = true
        }
    }
}
