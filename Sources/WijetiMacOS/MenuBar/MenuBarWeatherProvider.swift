import Foundation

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

    private(set) var reading: Reading?
    private var inFlight = false
    private let defaults: UserDefaults

    /// Called on the main queue after a successful or failed refresh.
    var onUpdate: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var usesFahrenheit: Bool {
        defaults.string(forKey: Key.units) == "imperial"
    }

    var celsius: Double? { reading?.celsius }

    /// Fetches when the cache is older than 30 minutes. Safe to call on every status refresh.
    func refreshIfNeeded(force: Bool = false) {
        if !force, let reading, Date().timeIntervalSince(reading.fetchedAt) < Self.refreshInterval {
            return
        }
        guard !inFlight,
              let latitude = defaults.string(forKey: Key.latitude), !latitude.isEmpty,
              let longitude = defaults.string(forKey: Key.longitude), !longitude.isEmpty,
              let url = URL(string:
                "https://api.open-meteo.com/v1/forecast?latitude=\(latitude)&longitude=\(longitude)&current=temperature_2m"
              )
        else {
            if reading != nil {
                reading = nil
                onUpdate?()
            }
            return
        }

        inFlight = true
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            var celsius: Double?
            if let data,
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let current = root["current"] as? [String: Any] {
                celsius = current["temperature_2m"] as? Double
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight = false
                self.reading = celsius.map { Reading(celsius: $0, fetchedAt: Date()) }
                self.onUpdate?()
            }
        }.resume()
    }
}
