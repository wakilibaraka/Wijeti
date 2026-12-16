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
