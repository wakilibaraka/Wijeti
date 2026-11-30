import Foundation
import ImageIO

/// The camera facts a dropped photo carries that can place it on the sun's arc.
public struct PhotoSolarMetadata: Equatable, Sendable {
    public var latitude: Double?
    public var longitude: Double?
    /// Capture time, interpreted in `timeZone` when one was recorded.
    public var captureDate: Date?
    public var timeZone: TimeZone?

    public init(latitude: Double? = nil, longitude: Double? = nil,
                captureDate: Date? = nil, timeZone: TimeZone? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.captureDate = captureDate
        self.timeZone = timeZone
    }

    public var hasCoordinates: Bool { latitude != nil && longitude != nil }
    public var hasCaptureTime: Bool { captureDate != nil }
    public var canMatchSolar: Bool { hasCoordinates && hasCaptureTime }
}

/// Reads EXIF GPS and capture time from an image without decoding its pixels.
///
/// ImageIO is part of the platform, not AppKit, so this stays in `WijetiCore` and the same
/// parser serves the studio, tests and any future headless importer.
public enum PhotoSolarMetadataReader {
    public static func read(url: URL) -> PhotoSolarMetadata {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        else { return PhotoSolarMetadata() }

        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any] ?? [:]

        let timeZone = Self.timeZone(from: exif)
        var metadata = PhotoSolarMetadata(timeZone: timeZone)
        metadata.captureDate = Self.captureDate(exif: exif, gps: gps, timeZone: timeZone)
        if let coordinate = Self.coordinate(from: gps) {
            metadata.latitude = coordinate.latitude
            metadata.longitude = coordinate.longitude
        }
        return metadata
    }

    // MARK: - GPS

    /// GPS values can arrive as `Double`, `NSNumber`, or a `[degrees, minutes, seconds]` array;
    /// and the sign lives in the separate N/S and E/W reference tags.
    static func coordinate(from gps: [String: Any]) -> (latitude: Double, longitude: Double)? {
        guard let latitude = value(gps[kCGImagePropertyGPSLatitude as String]),
              let longitude = value(gps[kCGImagePropertyGPSLongitude as String])
        else { return nil }
        let latitudeRef = (gps[kCGImagePropertyGPSLatitudeRef as String] as? String)?.uppercased()
        let longitudeRef = (gps[kCGImagePropertyGPSLongitudeRef as String] as? String)?.uppercased()
        let signedLatitude = latitudeRef == "S" ? -abs(latitude) : abs(latitude)
        let signedLongitude = longitudeRef == "W" ? -abs(longitude) : abs(longitude)
        guard signedLatitude.isFinite, signedLongitude.isFinite,
              abs(signedLatitude) <= 90, abs(signedLongitude) <= 180
        else { return nil }
        return (signedLatitude, signedLongitude)
    }

    static func value(_ raw: Any?) -> Double? {
        if let number = raw as? NSNumber { return number.doubleValue }
        if let double = raw as? Double { return double }
        if let parts = raw as? [NSNumber], parts.count == 3 {
            return parts[0].doubleValue + parts[1].doubleValue / 60 + parts[2].doubleValue / 3600
        }
        if let parts = raw as? [Double], parts.count == 3 {
            return parts[0] + parts[1] / 60 + parts[2] / 3600
        }
        return nil
    }

    // MARK: - Time

    static func captureDate(exif: [String: Any], gps: [String: Any], timeZone: TimeZone?) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone ?? TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"

        if let raw = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String,
           let date = formatter.date(from: raw) {
            return date
        }

        // Fall back to the GPS date/time stamp, which is UTC by definition.
        guard let dateStamp = gps[kCGImagePropertyGPSDateStamp as String] as? String else { return nil }
        let timeStamp = gps[kCGImagePropertyGPSTimeStamp as String] as? String ?? "00:00:00"
        let gpsFormatter = DateFormatter()
        gpsFormatter.locale = Locale(identifier: "en_US_POSIX")
        gpsFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        gpsFormatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return gpsFormatter.date(from: "\(dateStamp) \(timeStamp)")
    }

    static func timeZone(from exif: [String: Any]) -> TimeZone? {
        guard let offset = exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String else {
            return nil
        }
        // EXIF spells the offset "+02:00"; TimeZone wants "GMT+0200" or a seconds value.
        let normalized = offset.replacingOccurrences(of: ":", with: "")
        let sign = normalized.hasPrefix("-") ? -1 : 1
        let digits = normalized.trimmingCharacters(in: CharacterSet(charactersIn: "+-"))
        guard digits.count == 4, let hours = Int(digits.prefix(2)), let minutes = Int(digits.suffix(2))
        else { return nil }
        return TimeZone(secondsFromGMT: sign * (hours * 3600 + minutes * 60))
    }
}
