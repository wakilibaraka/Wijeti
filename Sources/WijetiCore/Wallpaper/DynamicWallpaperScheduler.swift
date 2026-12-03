import Foundation

/// Chooses which frame a dynamic pack should show. Pure so the choice is testable without
/// touching the desktop, a timer or AppKit.
public enum DynamicWallpaperScheduler {
    public static func frameIndex(
        in pack: DynamicWallpaperPack,
        at date: Date,
        latitude: Double? = nil,
        longitude: Double? = nil,
        isDark: Bool = false,
        timeZone: TimeZone = .current
    ) -> Int? {
        guard !pack.frames.isEmpty else { return nil }
        switch pack.mode {
        case .solar:
            let latitude = latitude ?? pack.latitude
            let longitude = longitude ?? pack.longitude
            guard let latitude, let longitude else { return nil }
            return solarFrameIndex(in: pack, latitude: latitude, longitude: longitude,
                                   date: date, timeZone: timeZone)
        case .time:
            return timeFrameIndex(in: pack, at: date, timeZone: timeZone)
        case .appearance:
            return isDark ? pack.darkIndex : pack.lightIndex
        }
    }

    /// Closest frame by Euclidean distance on `(altitude, azimuth)`. Frames missing either
    /// coordinate are skipped rather than treated as the horizon.
    public static func solarFrameIndex(
        in pack: DynamicWallpaperPack,
        latitude: Double,
        longitude: Double,
        date: Date,
        timeZone: TimeZone = .current
    ) -> Int? {
        let sun = SolarCalculator.position(
            latitude: latitude, longitude: longitude, date: date, timeZone: timeZone
        )
        return solarFrameIndex(in: pack, altitude: sun.altitude, azimuth: sun.azimuth)
    }

    public static func solarFrameIndex(
        in pack: DynamicWallpaperPack,
        altitude: Double,
        azimuth: Double
    ) -> Int? {
        guard altitude.isFinite, azimuth.isFinite else { return nil }
        var best: (index: Int, distance: Double)?
        for (index, frame) in pack.frames.enumerated() {
            guard let frameAltitude = frame.altitude, frameAltitude.isFinite,
                  let frameAzimuth = frame.azimuth,
                  let deltaAzimuth = SolarCalculator.wrappedAzimuthDelta(frameAzimuth, azimuth) else {
                continue
            }
            let deltaAltitude = frameAltitude - altitude
            let distance = sqrt(deltaAltitude * deltaAltitude + deltaAzimuth * deltaAzimuth)
            if best == nil || distance < best!.distance {
                best = (index, distance)
            }
        }
        return best?.index
    }

    /// The frame whose stop has most recently passed. Before the first stop of the day the last
    /// frame carries over, which is what a 24-hour timeline means at 02:00.
    public static func timeFrameIndex(
        in pack: DynamicWallpaperPack,
        at date: Date,
        timeZone: TimeZone = .current
    ) -> Int? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        return timeFrameIndex(in: pack, minutes: minutes)
    }

    public static func timeFrameIndex(in pack: DynamicWallpaperPack, minutes: Int) -> Int? {
        let stops = pack.frames.enumerated().compactMap { index, frame -> (Int, Int)? in
            guard let time = frame.timeMinutes else { return nil }
            return (index, time)
        }
        guard !stops.isEmpty else { return nil }
        let sorted = stops.sorted { $0.1 < $1.1 }
        if let passed = sorted.last(where: { $0.1 <= minutes }) { return passed.0 }
        return sorted.last?.0
    }
}
