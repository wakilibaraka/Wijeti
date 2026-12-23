import Foundation
import WijetiCore

/// Reads the Open-Meteo current temperature for the menu bar's weather glance.
///
/// Widgets fetch Open-Meteo themselves, but a status item cannot run a widget, so this is the one
/// native network read the menu bar adds. It uses the same coordinates the user already set for
/// their weather widgets (`DataSourceSettings`) and the same keyless endpoint, so there is no
/// second configuration surface and no API key. Cached for 30 minutes; a failure clears the
/// reading and the status item falls back to the phase-only icon.
final class MenuBarWeatherProvider {
    struct Reading {
        var celsius: Double
        var fetchedAt: Date
    }

    private enum Key {
        // Duplicated from `DataSourceSettings`, whose keys are private. Kept in sync with it.
        static let latitude = "dataSource.openMeteo.latitude"
        static let longitude = "dataSource.openMeteo.longitude"
        static let units = "dataSource.units"
    }

    static let refreshInterval: TimeInterval = 30 * 60
    static let failureRetryInterval: TimeInterval = 5 * 60
    static let didChangeNotification =
        Notification.Name("com.wijeti.menuBarWeatherDidChange")

    private(set) var reading: Reading?
    private var inFlight = false
    private var lastAttemptAt: Date?
    private let defaults: UserDefaults
    private let fetch: (URL, @escaping @Sendable (Data?) -> Void) -> Void
    private let now: () -> Date

    /// Called on the main queue after a successful or failed refresh.
    var onUpdate: (() -> Void)?

    init(
        defaults: UserDefaults = AppDefaults.current,
        now: @escaping () -> Date = Date.init,
        fetch: @escaping (URL, @escaping @Sendable (Data?) -> Void) -> Void = { url, completion in
            URLSession.shared.dataTask(with: url) { data, _, _ in
                completion(data)
            }.resume()
        }
    ) {
        self.defaults = defaults
        self.now = now
        self.fetch = fetch
    }

    var usesFahrenheit: Bool {
        defaults.string(forKey: Key.units) == "imperial"
    }

    var celsius: Double? { reading?.celsius }

    static func temperatureURL(latitude: String, longitude: String) -> URL? {
        guard let lat = Double(latitude), (-90...90).contains(lat),
              let lon = Double(longitude), (-180...180).contains(lon) else { return nil }
        return URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m")
    }

    static func temperature(from data: Data?) -> Double? {
        guard let data,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = root["current"] as? [String: Any] else { return nil }
        return current["temperature_2m"] as? Double
    }

    /// Fetches when the cache is older than 30 minutes. Safe to call on every status refresh.
    func refreshIfNeeded(force: Bool = false) {
        guard !inFlight else { return }

        let currentDate = now()
        guard let latitude = defaults.string(forKey: Key.latitude), !latitude.isEmpty,
              let longitude = defaults.string(forKey: Key.longitude), !longitude.isEmpty,
              let url = Self.temperatureURL(latitude: latitude, longitude: longitude)
        else {
            lastAttemptAt = nil
            if reading != nil {
                reading = nil
                onUpdate?()
                NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
            }
            return
        }

        if !force {
            if let reading, currentDate.timeIntervalSince(reading.fetchedAt) < Self.refreshInterval {
                return
            }
            if let lastAttemptAt, currentDate.timeIntervalSince(lastAttemptAt) < Self.failureRetryInterval {
                return
            }
        }

        inFlight = true
        fetch(url) { [weak self] data in
            let celsius = Self.temperature(from: data)
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight = false
                let completedAt = self.now()
                self.lastAttemptAt = completedAt
                if let celsius {
                    self.reading = Reading(celsius: celsius, fetchedAt: completedAt)
                }
                self.onUpdate?()
                NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
            }
        }
    }
}
