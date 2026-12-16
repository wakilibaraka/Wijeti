import Foundation
import WijetiCore

enum SolarPhase: String, CaseIterable, Sendable {
    case night, dawn, day, golden, dusk
}

enum WallpaperSky: String, CaseIterable, Sendable {
    case clear, cloudy, rain, snow, storm, fog

    init(_ condition: WeatherCondition) {
        switch condition {
        case .clear: self = .clear
        case .cloudy: self = .cloudy
        case .rain: self = .rain
        case .snow: self = .snow
        case .storm: self = .storm
        case .fog: self = .fog
        }
    }
}


/// What the picture's sky follows. `auto` uses the forecast the app already has; every other case pins both a sky
/// and a time of day, so a chosen atmosphere survives the next weather update until the user picks Auto again.
enum WallpaperMood: String, CaseIterable, Codable, Sendable {
    case auto
    case rainyEvening
    case goldenEvening
    case snowyDay
    case stormNight
    case clearNight

    /// The sky this mood paints, or nil for `auto` (follow the forecast).
    var lockedSky: WallpaperSky? {
        switch self {
        case .auto: return nil
        case .rainyEvening: return .rain
        case .goldenEvening: return .clear
        case .snowyDay: return .snow
        case .stormNight: return .storm
        case .clearNight: return .clear
        }
    }

    /// The time of day this mood paints, or nil for `auto` (follow the clock).
    var lockedSolarPhase: SolarPhase? {
        switch self {
        case .auto: return nil
        case .rainyEvening, .goldenEvening: return .golden
        case .snowyDay: return .day
        case .stormNight, .clearNight: return .night
        }
    }

    /// Resolve the picture's sky and phase. `auto` passes the live weather and clock through untouched; an override
    /// ignores both, which is the whole point of locking a mood.
    func resolve(weather: WallpaperSky, phase: SolarPhase) -> (sky: WallpaperSky, phase: SolarPhase) {
        guard let sky = lockedSky, let locked = lockedSolarPhase else { return (weather, phase) }
        return (sky, locked)
    }
}

// MARK: - DW-1 · environment mimicry (City · Countryside · Terrain)

/// What the user pinned. `auto` lets `TerrainMimicCatalog` pick from the weather location's own name and
/// latitude, so the wallpaper fits the place without another permission, network call or prompt.
enum WallpaperTerrain: String, CaseIterable, Codable, Sendable {
    case auto, city, countryside, terrain
    // DW-13 · the nature rotation. Each is a full painted scene (not a photo) that follows the clock,
    // the forecast and the moon; Auto distributes them across displays so every screen gets its own.
    case forest, river, mountain, hill, plain, grass, flower
}

/// A resolved scene. Terrain splits in two because "mountains" and "coast" are different pictures, and the
/// plan names both (`alpine`, `coast`); the pin stays the coarse three-way `WallpaperTerrain`.
enum WallpaperScene: String, CaseIterable, Sendable {
    case city, countryside, alpine, coast
    // DW-13 · nature scenes. The older four stay for stored settings and the Auto name/latitude rules.
    case forest, river, mountain, hill, plain, grass, flower
}

/// Everything a renderer needs for one frame: the sky, the light, the layered silhouettes and the three
/// hues the dock accent is sampled from. Pure and comparable, so the scene is unit-tested, not eyeballed.
struct WallpaperEnvironment: Equatable, Sendable {
    var scene: WallpaperScene
    var skyTop: SkyRGB
    var skyBottom: SkyRGB
    /// Sun/moon glow tint and how strong it is (0…1) — 0 when the sky is overcast.
    var glow: SkyRGB
    var glowStrength: Double
    /// Silhouette colours, farthest (lightest) to nearest (darkest) — 3 for the land scenes, 3 skyline bands
    /// for the city.
    var layers: [SkyRGB]
    /// Three hues the dock accent samples: sky top, horizon, nearest silhouette.
    var accent: [SkyRGB]
}

enum TerrainMimicCatalog {
    /// Words in a place name that make a scene the obvious pick. Lowercased, substring-matched: the feed
    /// gives a city name, not coordinates, and inventing a coastline detector would be a guess.
    static let cityWords = ["city", "downtown", "midtown", "uptown", "metropolis", "new york", "tokyo",
                            "london", "paris", "berlin", "madrid", "rome", "milan", "barcelona", "amsterdam",
                            "shanghai", "beijing", "shenzhen", "singapore", "dubai", "seoul", "sydney",
                            "chicago", "toronto", "boston", "miami", "los angeles", "san francisco"]
    static let coastWords = ["coast", "coastal", "beach", "bay", "harbour", "harbor", "port", "island",
                             "sea", "seaside", "shore", "marina", "lido", "riviera"]
    static let countrysideWords = ["farm", "field", "meadow", "valley", "village", "rural", "country",
                                   "hill", "hills", "pasture", "prairie", "vineyard", "ridge"]
    // DW-13 · a place name can now pick a nature scene, not only city/coast/countryside.
    static let forestWords = ["forest", "wood", "woods", "woodland", "pine", "timber", "jungle", "grove"]
    static let riverWords = ["river", "lake", "stream", "creek", "brook", "water", "falls", "rapids", "delta"]
    static let mountainWords = ["mountain", "mount", "peak", "alpine", "summit", "sierra", "andes", "himalaya"]
    static let hillWords = ["hill", "hills", "foothill", "knoll", "downs", "moor"]
    static let plainWords = ["plain", "plains", "prairie", "steppe", "tundra", "flatland", "savanna", "savannah"]
    static let grassWords = ["grass", "grassland", "meadow", "pasture", "green", "field"]
    static let flowerWords = ["flower", "flowers", "bloom", "blossom", "garden", "tulip", "lavender", "rose"]

    /// The scene to draw for a pin, the weather location's latitude and its name.
    static func resolve(_ terrain: WallpaperTerrain, latitude: Double? = nil, cityName: String = "") -> WallpaperScene {
        let name = cityName.lowercased()
        func names(_ words: [String]) -> Bool { words.contains { name.contains($0) } }
        switch terrain {
        case .city: return .city
        case .countryside: return .countryside
        case .terrain: return names(coastWords) ? .coast : .alpine
        case .forest: return .forest
        case .river: return .river
        case .mountain: return .mountain
        case .hill: return .hill
        case .plain: return .plain
        case .grass: return .grass
        case .flower: return .flower
        case .auto:
            if names(coastWords) { return .coast }
            if names(cityWords) { return .city }
            if names(forestWords) { return .forest }
            if names(riverWords) { return .river }
            if names(mountainWords) { return .mountain }
            if names(flowerWords) { return .flower }
            if names(plainWords) { return .plain }
            // DW-13 added grass; it must not swallow the DW-1 countryside rule: "Somerset Valley" is a
            // valley, and only a word that names grass itself resolves to the grass scene.
            if names(grassWords) { return .grass }
            if names(countrysideWords) { return .countryside }
            if names(hillWords) { return .hill }
            // No word to go on: high latitudes read as mountain country, everything else as countryside.
            if let latitude, abs(latitude) >= 45 { return .alpine }
            return .countryside
        }
    }

    /// The scene for one phase and sky. The sky comes from the same `SkyPalette` the pack paints with, so the
    /// wallpaper, the glass tint and the dock accent always agree; the layers are derived and darkened from it.
    static func environment(scene: WallpaperScene, phase: SolarPhase, sky: WallpaperSky) -> WallpaperEnvironment {
        let stops = SkyPalette.stops(phase: phase, sky: sky)
        let dark = phase == .night || phase == .dusk
        let glow = dark ? SkyRGB(r: 0.82, g: 0.87, b: 1.0) : SkyRGB(r: 1.0, g: 0.93, b: 0.76)
        let overcast = sky != .clear && sky != .cloudy
        let glowStrength = overcast ? 0.0 : (sky == .cloudy ? 0.18 : (phase == .day || phase == .golden ? 0.45 : 0.3))
        return WallpaperEnvironment(
            scene: scene,
            skyTop: stops.top,
            skyBottom: stops.bottom,
            glow: glow,
            glowStrength: glowStrength,
            layers: layers(for: scene, sky: stops.bottom, dark: dark),
            accent: [stops.top, stops.bottom, layers(for: scene, sky: stops.bottom, dark: dark).last ?? stops.bottom]
        )
    }

    /// Three silhouette bands. The city's are near-black skyline bands; the land scenes step down from the
    /// horizon colour so the nearest ridge reads heaviest.
    static func layers(for scene: WallpaperScene, sky: SkyRGB, dark: Bool) -> [SkyRGB] {
        let shade: SkyRGB = dark ? SkyRGB(r: 0.05, g: 0.06, b: 0.12) : SkyRGB(r: 0.16, g: 0.15, b: 0.22)
        switch scene {
        case .city:
            return [sky.mixed(with: shade, 0.55), sky.mixed(with: shade, 0.75), sky.mixed(with: shade, 0.9)]
        case .countryside:
            return [sky.mixed(with: shade, 0.30), sky.mixed(with: shade, 0.50), sky.mixed(with: shade, 0.70)]
        case .alpine:
            // Snow on the far ridge: it stays lighter than the sky's own horizon in daylight.
            let snow = dark ? sky.mixed(with: SkyRGB(r: 0.55, g: 0.6, b: 0.75), 0.25) : sky.mixed(with: SkyRGB(r: 1, g: 1, b: 1), 0.22)
            return [snow, sky.mixed(with: shade, 0.55), sky.mixed(with: shade, 0.8)]
        case .coast:
            let water = sky.mixed(with: SkyRGB(r: 0.04, g: 0.18, b: 0.32), dark ? 0.6 : 0.45)
            return [sky.mixed(with: shade, 0.35), sky.mixed(with: shade, 0.6), water]
        case .mountain:
            let snow = dark ? sky.mixed(with: SkyRGB(r: 0.55, g: 0.6, b: 0.75), 0.25) : sky.mixed(with: SkyRGB(r: 1, g: 1, b: 1), 0.24)
            return [snow, sky.mixed(with: shade, 0.52), sky.mixed(with: shade, 0.80)]
        case .forest:
            let green = SkyRGB(r: 0.10, g: 0.30, b: 0.16)
            return [sky.mixed(with: green, 0.38), sky.mixed(with: green, 0.58), sky.mixed(with: green, 0.80)]
        case .river:
            let water = sky.mixed(with: SkyRGB(r: 0.05, g: 0.24, b: 0.38), dark ? 0.55 : 0.42)
            return [sky.mixed(with: shade, 0.28), sky.mixed(with: shade, 0.46), water]
        case .hill:
            let green = SkyRGB(r: 0.16, g: 0.38, b: 0.22)
            return [sky.mixed(with: green, 0.30), sky.mixed(with: green, 0.52), sky.mixed(with: green, 0.72)]
        case .plain:
            let warm = SkyRGB(r: 0.34, g: 0.38, b: 0.20)
            return [sky.mixed(with: shade, 0.20), sky.mixed(with: warm, 0.42), sky.mixed(with: warm, 0.62)]
        case .grass:
            let green = SkyRGB(r: 0.14, g: 0.40, b: 0.18)
            return [sky.mixed(with: green, 0.34), sky.mixed(with: green, 0.56), sky.mixed(with: green, 0.76)]
        case .flower:
            let green = SkyRGB(r: 0.18, g: 0.34, b: 0.20)
            return [sky.mixed(with: green, 0.30), sky.mixed(with: green, 0.50), sky.mixed(with: green, 0.70)]
        }
    }

    /// DW-13 · the scenes to paint, one per display. Auto and Terrain rotate the nature list so a two-display desk
    /// never shows the same picture twice; a pinned scene stays on every display (the pin is an instruction).
    static let natureRotation: [WallpaperScene] = [
        .forest, .river, .mountain, .hill, .plain, .grass, .flower, .alpine, .countryside, .coast, .city
    ]

    static func scenes(for terrain: WallpaperTerrain, latitude: Double? = nil, cityName: String = "",
                       displayCount: Int) -> [WallpaperScene] {
        let count = max(displayCount, 1)
        let base = resolve(terrain, latitude: latitude, cityName: cityName)
        guard count > 1, terrain == .auto || terrain == .terrain else {
            return Array(repeating: base, count: count)
        }
        let start = natureRotation.firstIndex(of: base) ?? 0
        return (0..<count).map { natureRotation[(start + $0) % natureRotation.count] }
    }
}

struct CelestialPosition: Equatable, Sendable {
    var altitude: Double
    var azimuth: Double
}

/// Shared astronomy maths: absolute instants and an east-positive longitude only, so no calendar, time zone or
/// DST value can enter and the same `Date` gives the same sky wherever the Mac thinks it is.
enum CelestialMath {
    static let day = 86_400.0

    static func julianDay(_ date: Date) -> Double { date.timeIntervalSince1970 / day + 2_440_587.5 }
    static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
    static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
    static func normalizedDegrees(_ degrees: Double) -> Double {
        let wrapped = degrees.truncatingRemainder(dividingBy: 360)
        return wrapped < 0 ? wrapped + 360 : wrapped
    }

    /// Right ascension / declination → altitude / azimuth (standard equatorial-to-horizontal transform).
    static func horizontal(rightAscension: Double, declination: Double, date: Date,
                           latitude: Double, longitude: Double) -> CelestialPosition {
        let daysSinceJ2000 = julianDay(date) - 2_451_545.0
        let greenwich = normalizedDegrees(280.460_618_37 + 360.985_647_366_29 * daysSinceJ2000)
        let hourAngle = radians(greenwich + longitude) - rightAscension
        let phi = radians(latitude)
        let altitude = asin(sin(phi) * sin(declination) + cos(phi) * cos(declination) * cos(hourAngle))
        let azimuth = atan2(sin(hourAngle), cos(hourAngle) * sin(phi) - tan(declination) * cos(phi)) + .pi
        return CelestialPosition(altitude: degrees(altitude), azimuth: normalizedDegrees(degrees(azimuth)))
    }
}

/// The sun's place for an instant and a location (low-precision solar ephemeris; good to ~0.01° for a century).
enum SolarEphemeris {
    static func at(_ date: Date, latitude: Double, longitude: Double) -> CelestialPosition {
        let n = CelestialMath.julianDay(date) - 2_451_545.0
        let meanLongitude = CelestialMath.normalizedDegrees(280.460 + 0.985_647_4 * n)
        let meanAnomaly = CelestialMath.radians(CelestialMath.normalizedDegrees(357.528 + 0.985_600_3 * n))
        let ecliptic = CelestialMath.radians(meanLongitude + 1.915 * sin(meanAnomaly) + 0.020 * sin(2 * meanAnomaly))
        let obliquity = CelestialMath.radians(23.439 - 0.000_000_4 * n)
        let rightAscension = atan2(cos(obliquity) * sin(ecliptic), cos(ecliptic))
        let declination = asin(sin(obliquity) * sin(ecliptic))
        return CelestialMath.horizontal(rightAscension: rightAscension, declination: declination,
                                        date: date, latitude: latitude, longitude: longitude)
    }

}

struct SolarGlowPosition: Equatable, Sendable {
    var x: Double
    var y: Double

    static func at(_ date: Date, latitude: Double?, longitude: Double?, fallbackX: Double = 0.72, fallbackY: Double = 0.66) -> SolarGlowPosition {
        guard let latitude, let longitude else {
            return SolarGlowPosition(x: fallbackX, y: fallbackY)
        }
        let position = SolarEphemeris.at(date, latitude: latitude, longitude: longitude)
        let x = 0.5 + sin(CelestialMath.radians(position.azimuth)) * 0.42
        let y = 0.18 + min(max((position.altitude + 10) / 80, 0), 1) * 0.54
        return SolarGlowPosition(x: min(max(x, 0), 1), y: min(max(y, 0.18), 0.72))
    }
}

/// The moon's place for an instant and a location (abbreviated lunar ephemeris: mean longitude, anomaly and
/// argument of latitude, plus the main 6.3° evection term). Phase and illumination come from the existing
/// `MoonPhase` the weather panel already uses, so the wallpaper and the panel can never disagree.
enum LunarPosition {
    static func at(_ date: Date, latitude: Double, longitude: Double) -> CelestialPosition {
        let n = CelestialMath.julianDay(date) - 2_451_545.0
        let meanLongitude = CelestialMath.radians(CelestialMath.normalizedDegrees(218.316 + 13.176_396 * n))
        let meanAnomaly = CelestialMath.radians(CelestialMath.normalizedDegrees(134.963 + 13.064_993 * n))
        let argumentOfLatitude = CelestialMath.radians(CelestialMath.normalizedDegrees(93.272 + 13.229_350 * n))
        let ecliptic = meanLongitude + CelestialMath.radians(6.289) * sin(meanAnomaly)
        let latitudeEcliptic = CelestialMath.radians(5.128) * sin(argumentOfLatitude)
        let obliquity = CelestialMath.radians(23.439)
        let rightAscension = atan2(sin(ecliptic) * cos(obliquity) - tan(latitudeEcliptic) * sin(obliquity), cos(ecliptic))
        let declination = asin(sin(latitudeEcliptic) * cos(obliquity)
                               + cos(latitudeEcliptic) * sin(obliquity) * sin(ecliptic))
        return CelestialMath.horizontal(rightAscension: rightAscension, declination: declination,
                                        date: date, latitude: latitude, longitude: longitude)
    }
}

/// DW-9 — the cache key: a short, stable digest of everything that changes the pixels (the colours, the
/// atmosphere's numbers) plus the renderer version, so a palette, weather or code change is a new file instead of
/// macOS re-showing the old one. Pure and in Core, so the signature itself is unit-tested.
enum WallpaperFrameSignature {
    /// Bump when the drawing code changes; `version` is part of the digest and its own file-name prefix.
    static let version = 4

    static func of(_ environment: WallpaperEnvironment, _ atmosphere: SkyAtmosphere,
                   version: Int = version) -> String {
        func part(_ c: SkyRGB) -> String { "\(Int((c.r * 255).rounded()))-\(Int((c.g * 255).rounded()))-\(Int((c.b * 255).rounded()))" }
        func q(_ v: Double) -> String { String(Int((v * 1_000).rounded())) }
        func degBucket(_ v: Double) -> String { String(Int((v / 5.0).rounded())) }
        var parts = ["\(version)", environment.scene.rawValue, String(environment.layers.count), q(environment.glowStrength),
                     q(atmosphere.starOpacity), String(atmosphere.starCount), q(atmosphere.twinkleDepth),
                     atmosphere.meteor.rawValue, q(atmosphere.horizonGlow), q(atmosphere.moon.visibility),
                     q(atmosphere.moon.halo), q(atmosphere.moon.haze), q(atmosphere.moon.illumination),
                     atmosphere.moon.waxing ? "w" : "n", degBucket(atmosphere.moon.altitude), degBucket(atmosphere.moon.azimuth)]
        parts += [environment.skyTop, environment.skyBottom, environment.glow].map(part) + environment.layers.map(part)
        for band in atmosphere.clouds {
            parts += [band.family.rawValue, q(band.coverage), q(band.opacity), q(band.thickness), q(band.drift), q(band.speed)]
        }
        var value: UInt32 = 2_166_136_261
        for character in parts.joined(separator: "|").unicodeScalars { value = (value ^ character.value) &* 16_777_619 }
        return "\(version)" + String(value, radix: 16)
    }
}

enum CloudFamily: String, CaseIterable, Sendable { case cirrus, wisp, bank }

struct CloudBand: Equatable, Sendable {
    var family: CloudFamily
    var coverage: Double
    var opacity: Double
    var thickness: Double
    var drift: Double
    var speed: Double
}

enum Meteor: String, CaseIterable, Sendable { case none, faint, bright }

struct MoonAppearance: Equatable, Sendable {
    var visibility: Double
    var halo: Double
    var haze: Double
    /// 0 = new … 0.5 = full: which terminator the renderer draws.
    var fraction: Double
    var illumination: Double
    var waxing: Bool
    var altitude: Double
    var azimuth: Double
}

/// Everything DW-9's renderer needs to paint a sky, decided once and purely. `plan` reads no clock and touches
/// no files: the phase, the weather, the instant and the seed are all inputs.
struct SkyAtmosphere: Equatable, Sendable {
    var starOpacity: Double
    var starCount: Int
    var twinkleDepth: Double
    var meteor: Meteor
    var moon: MoonAppearance
    var clouds: [CloudBand]
    var horizonGlow: Double
}

extension SkyAtmosphere {
    private static let starBase: [SolarPhase: Double] = [.night: 1, .dusk: 0.55, .golden: 0.15, .dawn: 0.1, .day: 0]
    private static let skyStarCut: [WallpaperSky: Double] = [.clear: 1, .cloudy: 0.7, .fog: 0.4, .snow: 0.35, .rain: 0.2, .storm: 0.05]
    private static let moonBase: [SolarPhase: Double] = [.night: 1, .dusk: 0.55, .golden: 0.25, .dawn: 0.2, .day: 0]
    private static let skyHaze: [WallpaperSky: Double] = [.clear: 0.05, .cloudy: 0.35, .snow: 0.4, .rain: 0.6, .fog: 0.8, .storm: 0.9]
    private static let glowBase: [SolarPhase: Double] = [.night: 0.05, .dawn: 0.7, .day: 0.35, .golden: 0.9, .dusk: 0.5]
    private static let glowDim: [WallpaperSky: Double] = [.clear: 1, .cloudy: 0.7, .snow: 0.5, .fog: 0.6, .rain: 0.35, .storm: 0.15]

    /// `latitude`/`longitude` are optional only so the stage preview (which has no weather location) can still ask
    /// for a plan; with them the moon's altitude and azimuth are real, without them they are a plainer ladder value.
    static func plan(phase: SolarPhase, sky: WallpaperSky, date: Date, seed: UInt64,
                     latitude: Double? = nil, longitude: Double? = nil) -> SkyAtmosphere {
        let clamp: (Double) -> Double = { min(max($0, 0), 1) }
        let stars = clamp((starBase[phase] ?? 0) * (skyStarCut[sky] ?? 1))
        let haze = skyHaze[sky] ?? 0
        let moonVisibility = clamp((moonBase[phase] ?? 0) * (1 - haze * 0.7))
        let lunar: CelestialPosition? = if let latitude, let longitude {
            LunarPosition.at(date, latitude: latitude, longitude: longitude)
        } else {
            nil
        }
        let fraction = MoonPhase.fraction(at: date)
        let roll = Int((seed &+ UInt64(abs(Int(date.timeIntervalSince1970 / CelestialMath.day)))) % 8)
        let meteor: Meteor = stars >= 0.5 && (sky == .clear || sky == .cloudy || sky == .snow)
            ? (roll == 0 ? .bright : (roll < 3 ? .faint : .none)) : .none
        return SkyAtmosphere(
            starOpacity: stars,
            starCount: Int((stars * 120).rounded()),
            twinkleDepth: stars * 0.25,
            meteor: meteor,
            moon: MoonAppearance(visibility: moonVisibility,
                                 halo: moonVisibility * (1 - haze),
                                 haze: haze,
                                 fraction: fraction,
                                 illumination: MoonPhase.illumination(at: date),
                                 waxing: fraction < 0.5,
                                 altitude: lunar?.altitude ?? (moonVisibility * 45),
                                 azimuth: lunar?.azimuth ?? 0),
            clouds: cloudBands(for: sky),
            horizonGlow: clamp((glowBase[phase] ?? 0) * (glowDim[sky] ?? 1))
        )
    }

    /// family, coverage, opacity, thickness, drift, speed — one row per weather the wallpaper already draws.
    private static func cloudBands(for sky: WallpaperSky) -> [CloudBand] {
        let table: [WallpaperSky: [(CloudFamily, Double, Double, Double, Double, Double)]] = [
            .clear: [(.wisp, 0.12, 0.25, 0.18, 0.10, 0.20)],
            .cloudy: [(.cirrus, 0.35, 0.40, 0.16, 0.25, 0.30), (.wisp, 0.50, 0.35, 0.28, 0.30, 0.35)],
            .rain: [(.bank, 0.75, 0.60, 0.42, 0.55, 0.45), (.bank, 0.65, 0.50, 0.34, 0.65, 0.50), (.wisp, 0.50, 0.40, 0.22, 0.80, 0.60)],
            .storm: [(.bank, 0.90, 0.80, 0.50, 0.95, 0.80), (.bank, 0.85, 0.70, 0.44, 1.10, 0.85), (.bank, 0.80, 0.60, 0.36, 1.25, 0.90), (.cirrus, 0.60, 0.50, 0.20, 1.40, 1.00)],
            .snow: [(.wisp, 0.45, 0.35, 0.26, 0.30, 0.25), (.bank, 0.40, 0.30, 0.30, 0.40, 0.30)],
            .fog: [(.bank, 0.70, 0.20, 0.10, 0.20, 0.10), (.bank, 0.60, 0.15, 0.08, 0.30, 0.12)],
        ]
        return (table[sky] ?? []).map { CloudBand(family: $0.0, coverage: $0.1, opacity: $0.2,
                                                  thickness: $0.3, drift: $0.4, speed: $0.5) }
    }
}

public enum MoonPhase {
    /// Fraction of the synodic cycle: 0 = new moon, 0.5 = full, back to 1 = new.
    public static func fraction(at date: Date) -> Double {
        let synodic = 29.530588853
        let knownNew = 947_182_440.0 // 2000-01-06 18:14 UTC
        let days = (date.timeIntervalSince1970 - knownNew) / 86_400
        let f = (days / synodic).truncatingRemainder(dividingBy: 1)
        return f < 0 ? f + 1 : f
    }

    /// 0…1 lit fraction of the disc.
    public static func illumination(at date: Date) -> Double {
        (1 - cos(fraction(at: date) * 2 * .pi)) / 2
    }

    public static func illuminationText(at date: Date = Date()) -> String {
        "\(Int((illumination(at: date) * 100).rounded()))%"
    }

    public static func symbolName(at date: Date) -> String {
        switch Int((fraction(at: date) * 8).rounded()) % 8 {
        case 0: return "moonphase.new.moon"
        case 1: return "moonphase.waxing.crescent"
        case 2: return "moonphase.first.quarter"
        case 3: return "moonphase.waxing.gibbous"
        case 4: return "moonphase.full.moon"
        case 5: return "moonphase.waning.gibbous"
        case 6: return "moonphase.last.quarter"
        default: return "moonphase.waning.crescent"
        }
    }
}

import Foundation

/// Phase 10b-2 — colours of the built-in procedural "Sky" wallpaper pack. Pure, so the 30 looks are tested
/// and frozen; the CoreGraphics renderer lives in the app layer.
struct SkyRGB: Equatable, Sendable {
    var r: Double, g: Double, b: Double

    func mixed(with other: SkyRGB, _ t: Double) -> SkyRGB {
        SkyRGB(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }
}

enum SkyPalette {
    /// (top, bottom) gradient stops for a phase × sky pair.
    static func stops(phase: SolarPhase, sky: WallpaperSky) -> (top: SkyRGB, bottom: SkyRGB) {
        let base = baseStops(phase)
        let (target, amount) = weatherShift(sky, phase: phase)
        return (base.top.mixed(with: target, amount), base.bottom.mixed(with: target, amount))
    }

    private static func rgb(_ r: Int, _ g: Int, _ b: Int) -> SkyRGB {
        SkyRGB(r: Double(r) / 255, g: Double(g) / 255, b: Double(b) / 255)
    }

    private static func baseStops(_ phase: SolarPhase) -> (top: SkyRGB, bottom: SkyRGB) {
        switch phase {
        case .night: return (rgb(10, 16, 44), rgb(44, 40, 96))
        case .dawn: return (rgb(88, 92, 168), rgb(250, 168, 124))
        case .day: return (rgb(48, 140, 236), rgb(168, 214, 250))
        case .golden: return (rgb(92, 140, 214), rgb(255, 190, 110))
        case .dusk: return (rgb(54, 40, 112), rgb(232, 98, 108))
        }
    }

    /// Weather pulls the base toward a grey (or white for snow) by an amount; clear leaves it alone.
    private static func weatherShift(_ sky: WallpaperSky, phase: SolarPhase) -> (SkyRGB, Double) {
        let dark = phase == .night || phase == .dusk
        switch sky {
        case .clear: return (rgb(128, 128, 128), 0)
        case .cloudy: return (dark ? rgb(60, 64, 82) : rgb(150, 158, 172), 0.45)
        case .rain: return (dark ? rgb(38, 46, 62) : rgb(96, 110, 128), 0.6)
        case .storm: return (dark ? rgb(24, 26, 40) : rgb(58, 64, 82), 0.72)
        case .snow: return (dark ? rgb(120, 132, 156) : rgb(232, 240, 250), 0.55)
        case .fog: return (dark ? rgb(84, 90, 104) : rgb(200, 206, 214), 0.65)
        }
    }
}

// MARK: - DW-12 · the painted sky

/// The stops a frame's sky is painted with, the haze that air puts between two ridges, and the light the crests
/// catch. Pure: a function of the resolved environment alone, so the same frame paints identically every time.
struct WallpaperSkyLight: Equatable, Sendable {
    var zenith: SkyRGB
    var upper: SkyRGB
    var lower: SkyRGB
    var horizon: SkyRGB
    /// The air between the ridge bands — the horizon colour, warmed by the same glow the sky has.
    var haze: SkyRGB
    /// Sun / moon light: the rim of every ridge and the water's glitter path.
    var light: SkyRGB
}

enum WallpaperArt {
    /// Pushes a colour away from its own grey. The two palette stops a frame is built from are deliberately calm;
    /// the painted sky is not, or a 5K frame reads as a flat swatch instead of weather.
    static func vivid(_ c: SkyRGB, _ amount: Double) -> SkyRGB {
        func channel(_ v: Double) -> Double { min(max(v, 0), 1) }
        let grey = (c.r + c.g + c.b) / 3
        let k = 1 + amount
        return SkyRGB(r: channel(grey + (c.r - grey) * k),
                      g: channel(grey + (c.g - grey) * k),
                      b: channel(grey + (c.b - grey) * k))
    }

    /// Toward white and toward black: the two moves the sky and the ridge bodies are built from.
    static func lifted(_ c: SkyRGB, _ t: Double) -> SkyRGB { c.mixed(with: SkyRGB(r: 1, g: 1, b: 1), t) }
    static func deepened(_ c: SkyRGB, _ t: Double) -> SkyRGB { c.mixed(with: SkyRGB(r: 0.02, g: 0.02, b: 0.04), t) }

    /// The sky a frame is painted with. The horizon takes the environment's own glow, so the sun and moon, the
    /// haze between the ridges and the dock accent all belong to one light.
    static func light(for environment: WallpaperEnvironment) -> WallpaperSkyLight {
        let top = vivid(environment.skyTop, 0.34)
        let bottom = vivid(environment.skyBottom, 0.26)
        return WallpaperSkyLight(
            zenith: deepened(top, 0.14),
            upper: top.mixed(with: bottom, 0.46),
            // The glow warms the last degrees above the horizon; further down the sky keeps its own colour, which
            // is what stops a day frame from turning into grey haze.
            lower: bottom.mixed(with: environment.glow, 0.08),
            horizon: bottom.mixed(with: environment.glow, 0.20),
            // Air is a touch dimmer than the direct horizon light, never brighter, or the farthest ridge glows.
            haze: deepened(bottom.mixed(with: environment.glow, 0.30), 0.06),
            light: environment.glow
        )
    }

    /// How much of the light a ridge's crest catches: the farthest band most, the nearest almost none — the sun is
    /// behind all of them — scaled by how much glow the sky has at all.
    static func crestStrength(index: Int, of count: Int, glow: Double) -> Double {
        guard count > 0 else { return 0 }
        let depth = 1 - Double(index) / Double(count)
        return min(max(depth * depth * (0.35 + 0.65 * glow), 0), 1)
    }

    /// Air between two ridges: the farther band keeps more of the horizon's haze in front of it.
    static func hazeStrength(index: Int, of count: Int) -> Double {
        guard count > 1 else { return 0.18 }
        return 0.30 * (1 - Double(index) / Double(count - 1)) + 0.06
    }

    /// Fine relief on top of the main ridge: three short waves that differ per band, so the crest reads as rock and
    /// trees at 5K instead of a smooth curve. Bounded to −1…1.
    static func crag(x: Double, layer: Int) -> Double {
        let a = sin(x * (23.0 + Double(layer) * 5.3) + Double(layer) * 2.1)
        let b = sin(x * (57.0 + Double(layer) * 11.7) + 1.4)
        let c = sin(x * (131.0 + Double(layer) * 17.1) + 0.7)
        return 0.55 * a + 0.30 * b + 0.15 * c
    }

    /// The peak each ridge band rises to. Bands stacked on the same peak read as one flat fold, so every scene gives
    /// its bands their own summit and the silhouettes interleave like a real range.
    static func peakX(scene: WallpaperScene, layer: Int, of count: Int) -> Double {
        switch scene {
        case .coast, .river: return 0.28 + 0.14 * Double(layer % 3)
        case .alpine, .mountain: return [0.50, 0.30, 0.68][max(layer, 0) % 3]
        case .countryside, .hill, .plain, .grass, .flower, .forest:
            return [0.38, 0.62, 0.44][max(layer, 0) % 3]
        case .city: return 0.5
        }
    }

    /// The material a band is made of: a forest, a rock face, a sea cliff. The band keeps its own luminance — that is
    /// what places it in the stack — and takes the material's hue, mixed partly back toward the sky's own tint. Without
    /// this every ridge is a darkened sky and a nature wallpaper comes out grey.
    static func material(_ band: SkyRGB, scene: WallpaperScene) -> SkyRGB {
        let anchor: SkyRGB
        switch scene {
        case .countryside: anchor = SkyRGB(r: 0.22, g: 0.45, b: 0.28)
        case .alpine: anchor = SkyRGB(r: 0.34, g: 0.36, b: 0.48)
        case .coast: anchor = SkyRGB(r: 0.18, g: 0.34, b: 0.42)
        case .city: anchor = SkyRGB(r: 0.24, g: 0.24, b: 0.31)
        case .mountain: anchor = SkyRGB(r: 0.30, g: 0.34, b: 0.46)
        case .forest: anchor = SkyRGB(r: 0.10, g: 0.30, b: 0.16)
        case .river: anchor = SkyRGB(r: 0.12, g: 0.32, b: 0.36)
        case .hill: anchor = SkyRGB(r: 0.18, g: 0.40, b: 0.24)
        case .plain: anchor = SkyRGB(r: 0.36, g: 0.40, b: 0.22)
        case .grass: anchor = SkyRGB(r: 0.14, g: 0.42, b: 0.18)
        case .flower: anchor = SkyRGB(r: 0.20, g: 0.36, b: 0.22)
        }
        func luma(_ c: SkyRGB) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }
        let ratio = luma(band) / max(luma(anchor), 0.001)
        func channel(_ v: Double) -> Double { min(max(v, 0), 1) }
        let tinted = SkyRGB(r: channel(anchor.r * ratio), g: channel(anchor.g * ratio), b: channel(anchor.b * ratio))
        return tinted.mixed(with: band, 0.45)
    }
}
