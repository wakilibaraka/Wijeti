import Foundation

/// What the wallpaper follows. `off` is the default: nobody's desktop picture changes until the
/// user asks for it.
public enum WallpaperMode: String, Codable, CaseIterable, Sendable {
    case off
    case time
    case weather
    case both

    public var isActive: Bool { self != .off }

    /// Picker label. English for now, like the rest of Wijeti's own strings.
    public var title: String {
        switch self {
        case .off: return "Off"
        case .time: return "Time of day"
        case .weather: return "Weather"
        case .both: return "Both"
        }
    }
}

/// The five solar phases the Aesthetic pack is drawn for (see `Wallpapers/Aesthetic/README.md`
/// in KatiKati, which this pack format comes from).
public enum WallpaperPhase: String, Codable, CaseIterable, Sendable {
    case dawn
    case day
    case golden
    case dusk
    case night

    public var title: String {
        switch self {
        case .dawn: return "Dawn"
        case .day: return "Day"
        case .golden: return "Golden hour"
        case .dusk: return "Dusk"
        case .night: return "Night"
        }
    }
}

public enum WeatherCondition: String, Codable, CaseIterable, Sendable {
    case clear
    case cloudy
    case rain
    case snow
    case storm
    case fog

    /// Maps the sentence KatiKati publishes in `sharedData.weather.condition` onto a pack file.
    /// Unknown wording is `nil`, which lets the plan fall through instead of guessing.
    public init?(published: String?) {
        guard let raw = published?.lowercased(), !raw.isEmpty else { return nil }
        for candidate in WeatherCondition.allCases where raw.contains(candidate.rawValue) {
            self = candidate
            return
        }
        if raw.contains("drizzle") || raw.contains("shower") { self = .rain; return }
        if raw.contains("mist") || raw.contains("haze") { self = .fog; return }
        if raw.contains("thunder") { self = .storm; return }
        return nil
    }
}

/// Solar geometry without CoreLocation, AppKit or a network call: the same facts KatiKati's
/// engine derives, computed from the clock and a coordinate.
public enum SolarClock {
    /// Sun altitude in degrees, using the standard declination + hour-angle approximation.
    /// Accurate to a degree or so, which is all a phase boundary needs.
    public static func altitude(at date: Date, latitude: Double, longitude: Double) -> Double {
        let calendar = Calendar(identifier: .gregorian)
        let dayOfYear = Double(calendar.ordinality(of: .day, in: .year, for: date) ?? 1)
        let utcHour = utcHours(of: date)
        let declination = 23.44 * sin(2 * .pi * (dayOfYear - 81) / 365)
        let solarHour = (utcHour + longitude / 15).truncatingRemainder(dividingBy: 24)
        let hourAngle = (solarHour - 12) * 15
        let latRadians = latitude * .pi / 180
        let declRadians = declination * .pi / 180
        let hourRadians = hourAngle * .pi / 180
        let sinAltitude = sin(latRadians) * sin(declRadians)
            + cos(latRadians) * cos(declRadians) * cos(hourRadians)
        return asin(max(-1, min(1, sinAltitude))) * 180 / .pi
    }

    /// `dawn` covers the morning climb through the low sun, `golden` the evening one.
    public static func phase(at date: Date, latitude: Double, longitude: Double) -> WallpaperPhase {
        let altitude = altitude(at: date, latitude: latitude, longitude: longitude)
        let rising = isRising(at: date, longitude: longitude)
        if altitude >= 10 { return .day }
        if altitude >= 0 { return rising ? .dawn : .golden }
        if altitude >= -12 { return rising ? .dawn : .dusk }
        return .night
    }

    /// The next moment the phase changes, so the engine can arm one timer instead of polling.
    /// `nil` when nothing changes inside a day (polar summer and winter).
    public static func nextBoundary(
        after date: Date,
        latitude: Double,
        longitude: Double,
        step: TimeInterval = 300
    ) -> Date? {
        let current = phase(at: date, latitude: latitude, longitude: longitude)
        var probe = date
        for _ in 0..<Int((24 * 60 * 60) / step) {
            probe = probe.addingTimeInterval(step)
            if phase(at: probe, latitude: latitude, longitude: longitude) != current {
                return probe
            }
        }
        return nil
    }

    /// True before local solar noon. Compared by solar hour, not by clock hour, so a phase read
    /// at 06:00 in Nairobi is not called "rising" in Berlin.
    static func isRising(at date: Date, longitude: Double) -> Bool {
        let solarHour = (utcHours(of: date) + longitude / 15).truncatingRemainder(dividingBy: 24)
        let normalized = solarHour < 0 ? solarHour + 24 : solarHour
        return normalized < 12
    }

    private static func utcHours(of date: Date) -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Double(parts.hour ?? 0)
            + Double(parts.minute ?? 0) / 60
            + Double(parts.second ?? 0) / 3600
    }
}

/// The pack rules: which file in the folder the current phase and sky should show.
///
/// KatiKati's Aesthetic pack defines these names — `<phase>.jpg` for Time, `default.jpg` as the
/// sky-neutral frame, per-condition files when a pack has them. `both` therefore prefers the
/// phase picture and only then the sky, which is what the pack's own README documents.
public struct WallpaperPack: Equatable, Sendable {
    public let files: Set<String>
    public static let fallbackFile = "default.jpg"

    public init(files: Set<String>) {
        self.files = files
    }

    public init(fileNames: [String]) {
        self.files = Set(fileNames)
    }

    public func fileName(for mode: WallpaperMode, phase: WallpaperPhase, condition: WeatherCondition?) -> String? {
        guard mode.isActive else { return nil }
        var candidates: [String] = []
        switch mode {
        case .off:
            return nil
        case .time:
            candidates = ["\(phase.rawValue).jpg"]
        case .weather:
            candidates = condition.map { ["\($0.rawValue).jpg", Self.fallbackFile] } ?? [Self.fallbackFile]
        case .both:
            candidates = ["\(phase.rawValue).jpg"]
            if let condition { candidates.append("\(condition.rawValue).jpg") }
            candidates.append(Self.fallbackFile)
        }
        return candidates.first { files.contains($0) }
    }
}
