import EventKit
import Foundation
import WijetiCore

/// Wijeti's own weather, calendar and now-playing feeds.
///
/// KatiKati used to publish these through `katikati-state.json` on a 20 s timer. Each app now
/// fetches its own data, so the bridge only supplies optional preferences (the weather city the
/// user picked) and Wijeti keeps working when KatiKati is closed.
final class NativeFeeds {
    static let shared = NativeFeeds()
    static let nowPlayingDidChangeNotification = Notification.Name("com.wijeti.nativeFeeds.nowPlayingDidChange")

    private let probe = NowPlayingProbe()
    private let eventStore = EKEventStore()
    private let weatherInterval: TimeInterval = 15 * 60
    private let calendarInterval: TimeInterval = 5 * 60
    private let nowPlayingInterval: TimeInterval = 3

    private weak var bridge: BridgeHost?
    private var weatherTimer: Timer?
    private var calendarTimer: Timer?
    private var nowPlayingTimer: Timer?
    private var started = false
    private var preferenceObservers: [NSObjectProtocol] = []
    private var lastLocalLocationSignature: String?
    private var lastPublishedLocationSignature: String?
    private var lastKatiKatiWeatherPrefs: WeatherPreferenceSync?

    private(set) var weather: WeatherSnapshot?
    private(set) var calendarEvents: [CalendarEventSnapshot] = []
    private(set) var nowPlaying: NowPlayingSnapshot?

    private init() {}

    func start(bridge: BridgeHost) {
        self.bridge = bridge
        guard !started else { return }
        started = true
        refreshNowPlaying()
        refreshWeather()
        refreshCalendar()
        nowPlayingTimer = Self.timer(interval: nowPlayingInterval) { [weak self] in self?.refreshNowPlaying() }
        weatherTimer = Self.timer(interval: weatherInterval) { [weak self] in self?.refreshWeather() }
        calendarTimer = Self.timer(interval: calendarInterval) { [weak self] in self?.refreshCalendar() }
        lastLocalLocationSignature = localLocationSignature()
        installWeatherPreferenceObservers()
    }

    // MARK: - Weather preference sync (two-way)

    private func installWeatherPreferenceObservers() {
        let center = NotificationCenter.default
        let mainQueue = OperationQueue.main
        preferenceObservers.append(center.addObserver(
            forName: MenuBarPreferences.didChangeNotification, object: nil, queue: mainQueue
        ) { [weak self] _ in
            self?.publishMenuBarTemperatureUnitChange()
        })
        preferenceObservers.append(center.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: mainQueue
        ) { [weak self] _ in
            self?.publishLocalLocationChangeIfNeeded()
        })
        preferenceObservers.append(DistributedNotificationCenter.default().addObserver(
            forName: BridgeContract.katiKatiChanged, object: nil, queue: mainQueue
        ) { [weak self] _ in
            self?.refreshWeatherWhenKatiKatiPreferencesChange()
        })
    }

    private func localLocationSignature() -> String {
        let defaults = UserDefaults.standard
        let city = defaults.string(forKey: "dataSource.openMeteo.city") ?? ""
        let lat = defaults.string(forKey: "dataSource.openMeteo.latitude") ?? ""
        let lon = defaults.string(forKey: "dataSource.openMeteo.longitude") ?? ""
        return "\(city)|\(lat)|\(lon)"
    }

    private func localWeatherLocation() -> WeatherPreferenceSync? {
        let defaults = UserDefaults.standard
        guard let latRaw = defaults.string(forKey: "dataSource.openMeteo.latitude"),
              let lonRaw = defaults.string(forKey: "dataSource.openMeteo.longitude"),
              let latitude = Double(latRaw), let longitude = Double(lonRaw),
              (-90...90).contains(latitude), (-180...180).contains(longitude)
        else { return nil }
        let city = defaults.string(forKey: "dataSource.openMeteo.city")
        return WeatherPreferenceSync(cityName: city?.isEmpty == false ? city : nil,
                                     latitude: latitude, longitude: longitude)
    }

    private func baseWeatherPreferences() -> WeatherPreferenceSync {
        if let prefs = bridge?.katiKatiState?.weatherPreferences { return prefs }
        return localWeatherLocation() ?? WeatherPreferenceSync()
    }

    /// A menu-bar unit choice is an explicit user edit in Wijeti. Publish it with `editedAt` so
    /// KatiKati adopts the same unit once; the current place is carried along unchanged.
    private func publishMenuBarTemperatureUnitChange() {
        let unit: String
        switch MenuBarPreferences.load().temperatureUnit {
        case .celsius: unit = "celsius"
        case .fahrenheit: unit = "fahrenheit"
        case .matchWidgets: return
        }
        var prefs = baseWeatherPreferences()
        guard prefs.temperatureUnit != unit else { return }
        prefs.temperatureUnit = unit
        prefs.windUnit = prefs.windUnit ?? "kmh"
        prefs.editedAt = Date().timeIntervalSince1970
        bridge?.publishWeatherPreferences(prefs)
        refreshWeather()
    }

    /// External weather widgets and the old data-source settings write `dataSource.openMeteo.*`
    /// directly. Treat a location change there as an explicit edit too.
    private func publishLocalLocationChangeIfNeeded() {
        let signature = localLocationSignature()
        guard signature != lastLocalLocationSignature else { return }
        lastLocalLocationSignature = signature
        guard let location = localWeatherLocation(),
              signature != lastPublishedLocationSignature else { return }
        lastPublishedLocationSignature = signature
        var prefs = baseWeatherPreferences()
        prefs.cityName = location.cityName
        prefs.latitude = location.latitude
        prefs.longitude = location.longitude
        switch MenuBarPreferences.load().temperatureUnit {
        case .celsius: prefs.temperatureUnit = "celsius"
        case .fahrenheit: prefs.temperatureUnit = "fahrenheit"
        case .matchWidgets: prefs.temperatureUnit = prefs.temperatureUnit ?? "celsius"
        }
        prefs.windUnit = prefs.windUnit ?? "kmh"
        prefs.editedAt = Date().timeIntervalSince1970
        bridge?.publishWeatherPreferences(prefs)
        refreshWeather()
    }

    /// KatiKati republishes after adopting the city or units, so refresh the native fetch instead
    /// of waiting for the 15-minute timer.
    private func refreshWeatherWhenKatiKatiPreferencesChange() {
        let next = bridge?.katiKatiState?.weatherPreferences
        guard next != lastKatiKatiWeatherPrefs else { return }
        lastKatiKatiWeatherPrefs = next
        refreshWeather()
    }

    private static func timer(interval: TimeInterval, fire: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in fire() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    func snapshot() -> SharedData {
        SharedData(weather: weather, nowPlaying: nowPlaying, calendarEvents: calendarEvents)
    }

    // MARK: - Weather

    private struct WeatherEndpoint {
        var latitude: Double
        var longitude: Double
        var place: String?
    }

    private func weatherEndpoint() -> WeatherEndpoint? {
        if let prefs = bridge?.katiKatiState?.weatherPreferences,
           let latitude = prefs.latitude, let longitude = prefs.longitude {
            return WeatherEndpoint(latitude: latitude, longitude: longitude, place: prefs.cityName)
        }
        let defaults = UserDefaults.standard
        guard let latRaw = defaults.string(forKey: "dataSource.openMeteo.latitude"),
              let lonRaw = defaults.string(forKey: "dataSource.openMeteo.longitude"),
              let latitude = Double(latRaw), let longitude = Double(lonRaw)
        else { return nil }
        return WeatherEndpoint(latitude: latitude, longitude: longitude, place: nil)
    }

    func refreshWeather() {
        guard let endpoint = weatherEndpoint(),
              let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(endpoint.latitude)&longitude=\(endpoint.longitude)&current=temperature_2m,weather_code")
        else {
            if weather != nil { weather = nil }
            return
        }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self, let parsed = Self.parseWeather(data, place: endpoint.place) else { return }
            DispatchQueue.main.async {
                self.weather = parsed
            }
        }.resume()
    }

    /// Maps an Open-Meteo `weather_code` to KatiKati's condition wording, so
    /// `WeatherCondition(published:)` resolves the same pack family in both apps.
    static func conditionText(forCode code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1, 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Fog"
        case 51...57: return "Drizzle"
        case 61...67: return "Rain"
        case 71...77: return "Snow"
        case 80...82: return "Rain showers"
        case 85, 86: return "Snow showers"
        case 95...99: return "Thunderstorm"
        default: return "Cloudy"
        }
    }

    static func symbolName(forCode code: Int) -> String {
        switch code {
        case 0: return "sun.max.fill"
        case 1, 2: return "cloud.sun.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func parseWeather(_ data: Data?, place: String?) -> WeatherSnapshot? {
        guard let data,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = root["current"] as? [String: Any],
              let temperature = current["temperature_2m"] as? Double,
              let code = current["weather_code"] as? Int
        else { return nil }
        return WeatherSnapshot(
            temperatureCelsius: temperature,
            symbol: symbolName(forCode: code),
            condition: conditionText(forCode: code),
            place: place,
            units: "metric"
        )
    }

    // MARK: - Calendar

    func refreshCalendar() {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        let start = Date()
        let end = start.addingTimeInterval(24 * 3600)
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = eventStore.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .prefix(8)
            .map { event in
                CalendarEventSnapshot(
                    id: event.eventIdentifier ?? UUID().uuidString,
                    title: event.title ?? "",
                    start: event.startDate.timeIntervalSince1970,
                    end: event.endDate.timeIntervalSince1970,
                    isAllDay: event.isAllDay,
                    colorRGB: []
                )
            }
        DispatchQueue.main.async { [weak self] in
            self?.calendarEvents = Array(events)
        }
    }

    // MARK: - Now Playing

    func refreshNowPlaying() {
        let next = probe.snapshot(maxAge: nowPlayingInterval)
        guard next != nowPlaying else { return }
        nowPlaying = next
        NotificationCenter.default.post(name: Self.nowPlayingDidChangeNotification, object: nil)
    }

    /// The rich track (with artwork data) for the music wallpaper.
    func richTrack() -> NowPlayingRichTrack? {
        probe.track(maxAge: nowPlayingInterval)
    }
}
