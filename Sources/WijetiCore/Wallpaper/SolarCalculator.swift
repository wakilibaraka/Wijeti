import Foundation

/// The sun's position for one instant, in the conventions macOS wallpapers use:
/// azimuth 0° = North, 90° = East; altitude positive above the horizon.
public struct SolarPosition: Equatable, Sendable {
    public var altitude: Double
    public var azimuth: Double
    public var declination: Double
    public var equationOfTimeMinutes: Double

    public init(altitude: Double, azimuth: Double, declination: Double, equationOfTimeMinutes: Double) {
        self.altitude = altitude
        self.azimuth = azimuth
        self.declination = declination
        self.equationOfTimeMinutes = equationOfTimeMinutes
    }
}

public struct SolarSample: Equatable, Sendable, Codable {
    public var timestamp: Date
    public var altitude: Double
    public var azimuth: Double

    public init(timestamp: Date, altitude: Double, azimuth: Double) {
        self.timestamp = timestamp
        self.altitude = altitude
        self.azimuth = azimuth
    }
}

/// A local day of sun positions, with the crossings the Solar timeline draws.
public struct SolarDay: Equatable, Sendable {
    public var samples: [SolarSample]
    public var sunrise: Date?
    public var sunset: Date?
    public var solarNoon: Date
    /// True when the sun never rises that day (polar night), false when it never sets.
    public var isPolarNight: Bool

    public init(samples: [SolarSample], sunrise: Date?, sunset: Date?, solarNoon: Date, isPolarNight: Bool) {
        self.samples = samples
        self.sunrise = sunrise
        self.sunset = sunset
        self.solarNoon = solarNoon
        self.isPolarNight = isPolarNight
    }

    public var isPolarDay: Bool { sunrise == nil && sunset == nil && !isPolarNight }
}

/// NOAA solar position equations, implemented directly from the published spreadsheet
/// (`NOAA_Solar_Calculations_day.xls`): Julian day → Julian century → geometric longitude and
/// anomaly → apparent longitude → obliquity → declination and equation of time → hour angle.
///
/// All angles are degrees at the API surface, radians internally. No network, no AppKit.
public enum SolarCalculator {
    /// Standard refraction-corrected horizon used for sunrise/sunset: 90.833°.
    public static let sunriseZenith = 90.833

    public static func position(
        latitude: Double,
        longitude: Double,
        date: Date,
        timeZone: TimeZone = .current
    ) -> SolarPosition {
        let utc = utcComponents(date)
        let jd = julianDay(
            year: utc.year, month: utc.month, day: utc.day,
            hour: Double(utc.hour) + Double(utc.minute) / 60 + Double(utc.second) / 3600
        )
        return position(latitude: latitude, longitude: longitude, julianDay: jd)
    }

    /// The day's arc at 10-minute resolution for the timeline strip, plus sunrise, sunset and
    /// solar noon. Polar days and nights return nil crossings rather than invented times.
    public static func day(
        latitude: Double,
        longitude: Double,
        date: Date,
        timeZone: TimeZone = .current,
        sampleInterval: TimeInterval = 10 * 60
    ) -> SolarDay {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let start = calendar.startOfDay(for: date)
        let step = sampleInterval > 0 ? sampleInterval : 10 * 60
        let noonDate = calendar.date(byAdding: .hour, value: 12, to: start) ?? start
        let utc = utcComponents(noonDate)
        let jdNoon = julianDay(
            year: utc.year, month: utc.month, day: utc.day, hour: 12.0
        )

        var samples: [SolarSample] = []
        var offset: TimeInterval = 0
        while offset <= 24 * 60 * 60 {
            let instant = start.addingTimeInterval(offset)
            let utcInstant = utcComponents(instant)
            let jd = julianDay(
                year: utcInstant.year, month: utcInstant.month, day: utcInstant.day,
                hour: Double(utcInstant.hour) + Double(utcInstant.minute) / 60 + Double(utcInstant.second) / 3600
            )
            let position = position(latitude: latitude, longitude: longitude, julianDay: jd)
            samples.append(SolarSample(timestamp: instant, altitude: position.altitude, azimuth: position.azimuth))
            offset += step
        }

        let noonPosition = position(latitude: latitude, longitude: longitude, julianDay: jdNoon)
        let cosineHourAngle = cos(radians(sunriseZenith)) /
            (cos(radians(latitude)) * cos(radians(noonPosition.declination))) -
            tan(radians(latitude)) * tan(radians(noonPosition.declination))

        // The NOAA noon expression is UTC minutes; a local clock needs the zone's offset for
        // that day (which already includes DST).
        let zoneOffset = Double(timeZone.secondsFromGMT(for: noonDate)) / 60
        let noonMinutesUTC = 720 - 4 * longitude - noonPosition.equationOfTimeMinutes
        var noonMinutes = (noonMinutesUTC + zoneOffset).truncatingRemainder(dividingBy: 1440)
        if noonMinutes < 0 { noonMinutes += 1440 }

        var sunrise: Date?
        var sunset: Date?
        var polarNight = false
        if cosineHourAngle > 1 {
            polarNight = true
        } else if cosineHourAngle >= -1 {
            let halfDay = degrees(acos(cosineHourAngle)) * 4
            sunrise = start.addingTimeInterval((noonMinutes - halfDay) * 60)
            sunset = start.addingTimeInterval((noonMinutes + halfDay) * 60)
        }

        return SolarDay(
            samples: samples,
            sunrise: sunrise,
            sunset: sunset,
            solarNoon: start.addingTimeInterval(noonMinutes * 60),
            isPolarNight: polarNight
        )
    }

    /// Nearest point on the arc to an arbitrary sun position, for matching a photo's EXIF data
    /// against a day curve.
    public static func nearestSample(to altitude: Double, azimuth: Double, in day: SolarDay) -> SolarSample? {
        day.samples.min {
            distance(altitude: altitude, azimuth: azimuth, to: $0)
                < distance(altitude: altitude, azimuth: azimuth, to: $1)
        }
    }

    /// Equirectangular distance with the azimuth wrap handled, matching Equinox's Euclidean
    /// (altitude, azimuth) matching rule.
    public static func wrappedAzimuthDelta(_ lhs: Double, _ rhs: Double) -> Double? {
        guard lhs.isFinite, rhs.isFinite else { return nil }
        var delta = (lhs - rhs).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return delta
    }

    public static func distance(altitude: Double, azimuth: Double, to sample: SolarSample) -> Double {
        guard altitude.isFinite, sample.altitude.isFinite,
              let deltaAzimuth = wrappedAzimuthDelta(azimuth, sample.azimuth) else {
            return .infinity
        }
        let deltaAltitude = altitude - sample.altitude
        return sqrt(deltaAltitude * deltaAltitude + deltaAzimuth * deltaAzimuth)
    }

    // MARK: - Sun time helpers

    /// Sunrise/sunset formatted for the timeline labels.
    public static func clockLabel(for date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    // MARK: - NOAA internals

    private static func position(latitude: Double, longitude: Double, julianDay jd: Double) -> SolarPosition {
        let t = (jd - 2451545.0) / 36525.0

        var meanLongitude = 280.46646 + t * (36000.76983 + t * 0.0003032)
        meanLongitude = meanLongitude.truncatingRemainder(dividingBy: 360)
        let meanAnomaly = 357.52911 + t * (35999.05029 - 0.0001537 * t)
        let eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)

        let center = sin(radians(meanAnomaly)) * (1.914602 - t * (0.004817 + 0.000014 * t))
            + sin(radians(2 * meanAnomaly)) * (0.019993 - 0.000101 * t)
            + sin(radians(3 * meanAnomaly)) * 0.000289
        let trueLongitude = meanLongitude + center

        let omega = 125.04 - 1934.136 * t
        let apparentLongitude = trueLongitude - 0.00569 - 0.00478 * sin(radians(omega))

        let meanObliquity = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let obliquity = meanObliquity + 0.00256 * cos(radians(omega))

        let declination = degrees(asin(sin(radians(obliquity)) * sin(radians(apparentLongitude))))

        let y = pow(tan(radians(obliquity) / 2), 2)
        let equationOfTime = 4 * degrees(
            y * sin(radians(2 * meanLongitude))
                - 2 * eccentricity * sin(radians(meanAnomaly))
                + 4 * eccentricity * y * sin(radians(meanAnomaly)) * cos(radians(2 * meanLongitude))
                - 0.5 * y * y * sin(radians(4 * meanLongitude))
                - 1.25 * eccentricity * eccentricity * sin(radians(2 * meanAnomaly))
        )

        // True solar time in minutes, then the hour angle. Longitude is east-positive; the
        // Julian day was built from UTC, so no separate time-zone correction is needed here.
        let utcMinutes = (jd - floor(jd) + 0.5).truncatingRemainder(dividingBy: 1) * 1440
        var trueSolarTime = utcMinutes + equationOfTime + 4 * longitude
        trueSolarTime = trueSolarTime.truncatingRemainder(dividingBy: 1440)
        var hourAngle = trueSolarTime / 4 - 180
        if hourAngle < -180 { hourAngle += 360 }

        let latitudeRad = radians(latitude)
        let declinationRad = radians(declination)
        let hourAngleRad = radians(hourAngle)
        let cosineZenith = sin(latitudeRad) * sin(declinationRad)
            + cos(latitudeRad) * cos(declinationRad) * cos(hourAngleRad)
        let zenith = degrees(acos(min(1, max(-1, cosineZenith))))

        // NOAA's azimuth formula, normalised to 0…360 with North at 0.
        var azimuth = degrees(atan2(
            sin(hourAngleRad),
            cos(hourAngleRad) * sin(latitudeRad) - tan(declinationRad) * cos(latitudeRad)
        )) + 180
        azimuth = azimuth.truncatingRemainder(dividingBy: 360)
        if azimuth < 0 { azimuth += 360 }

        return SolarPosition(
            altitude: 90 - zenith,
            azimuth: azimuth,
            declination: declination,
            equationOfTimeMinutes: equationOfTime
        )
    }

    private static func julianDay(year: Int, month: Int, day: Int, hour: Double) -> Double {
        var y = year
        var m = month
        if m <= 2 {
            y -= 1
            m += 12
        }
        let a = floor(Double(y) / 100)
        let b = 2 - a + floor(a / 4)
        return floor(365.25 * Double(y + 4716))
            + floor(30.6001 * Double(m + 1))
            + Double(day) + b - 1524.5 + hour / 24
    }

    private static func utcComponents(_ date: Date) -> (year: Int, month: Int, day: Int,
                                                        hour: Int, minute: Int, second: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return (
            parts.year ?? 2000, parts.month ?? 1, parts.day ?? 1,
            parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0
        )
    }

    private static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
    private static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
}
