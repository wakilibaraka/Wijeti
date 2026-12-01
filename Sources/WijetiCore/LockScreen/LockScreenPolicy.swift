import Foundation

public struct LockScreenRow: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var timeLabel: String
    public var countdownLabel: String?
    public var isOngoing: Bool
    public var colorRGB: [Double]
    /// When the row starts, so event rows and locally computed holiday rows merge into the one
    /// order the card shows.
    public var start: TimeInterval

    public init(id: String, title: String, timeLabel: String, countdownLabel: String?,
                isOngoing: Bool, colorRGB: [Double], start: TimeInterval = 0) {
        self.id = id
        self.title = title
        self.timeLabel = timeLabel
        self.countdownLabel = countdownLabel
        self.isOngoing = isOngoing
        self.colorRGB = colorRGB
        self.start = start
    }
}

public struct LockScreenGlance: Equatable, Sendable, Identifiable {
    public var id: String
    public var symbol: String
    public var text: String

    public init(id: String, symbol: String, text: String) {
        self.id = id
        self.symbol = symbol
        self.text = text
    }
}

/// Pure decisions for the lock surface: which events survive, how they are redacted, how a
/// countdown reads, and how tall the card stack may be.
///
/// The wire model (`SharedData`) is already redacted by its writer when the user chose private
/// detail, so these functions only enforce the limit and the wording — they never re-expose a
/// title that was stripped upstream.
public enum LockScreenPolicy {
    /// Upcoming, not-yet-ended events, soonest first, capped at `limit`.
    public static func rows(
        from events: [CalendarEventSnapshot],
        now: Date,
        detail: LockScreenDetail,
        limit: Int = 3,
        busyPlaceholder: String = "Busy",
        timeZone: TimeZone = .current
    ) -> [LockScreenRow] {
        guard limit > 0 else { return [] }
        let nowInterval = now.timeIntervalSince1970
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return events
            .filter { $0.end > nowInterval }
            .sorted { $0.start < $1.start }
            .prefix(limit)
            .map { event in
                let start = Date(timeIntervalSince1970: event.start)
                let isOngoing = event.start <= nowInterval && event.end > nowInterval
                return LockScreenRow(
                    id: event.id,
                    title: detail == .busyOnly ? busyPlaceholder : event.title,
                    timeLabel: event.isAllDay ? "" : formatter.string(from: start),
                    countdownLabel: countdown(from: event.start, to: event.end, now: now, isOngoing: isOngoing,
                                              isAllDay: event.isAllDay),
                    isOngoing: isOngoing,
                    colorRGB: event.colorRGB,
                    start: event.start
                )
            }
    }

    /// Event rows and holiday rows in one list, soonest first, capped so the card stays small.
    ///
    /// Holidays are built separately rather than as calendar events on purpose: an event row is
    /// redacted to "Busy" when the user asked for busy-only, and a public holiday is not private
    /// information, so its name has to survive that setting.
    public static func merging(
        _ eventRows: [LockScreenRow],
        with holidayRows: [LockScreenRow],
        limit: Int = 3
    ) -> [LockScreenRow] {
        guard limit > 0 else { return [] }
        return Array((eventRows + holidayRows).sorted { $0.start < $1.start }.prefix(limit))
    }

    /// "Now", "12m", "3h 5m", "2d", and `nil` once it has ended.
    public static func countdown(from start: TimeInterval, to end: TimeInterval, now: Date,
                                 isOngoing: Bool? = nil, isAllDay: Bool = false) -> String? {
        let nowInterval = now.timeIntervalSince1970
        if isAllDay { return nil }
        let ongoing = isOngoing ?? (start <= nowInterval && end > nowInterval)
        if ongoing { return "Now" }
        if end <= nowInterval { return nil }
        let seconds = start - nowInterval
        if seconds <= 0 { return "Now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours < 24 { return remainder == 0 ? "\(hours)h" : "\(hours)h \(remainder)m" }
        return "\(hours / 24)d"
    }

    /// Focus, temperature and the next event, in the order a glance reads best.
    public static func glances(
        shared: SharedData,
        now: Date,
        focusRemaining: String? = nil
    ) -> [LockScreenGlance] {
        var items: [LockScreenGlance] = []
        if let focus = trimmed(focusRemaining) {
            items.append(LockScreenGlance(id: "focus", symbol: "moon.fill", text: focus))
        }
        if let weather = shared.weather, let temperature = weather.temperatureCelsius {
            items.append(LockScreenGlance(
                id: "weather",
                symbol: trimmed(weather.symbol) ?? "cloud.fill",
                text: "\(Int(temperature.rounded()))°"
            ))
        }
        if let next = shared.calendarEvents
            .filter({ $0.end > now.timeIntervalSince1970 })
            .min(by: { $0.start < $1.start }),
           let countdown = countdown(from: next.start, to: next.end, now: now, isAllDay: next.isAllDay) {
            items.append(LockScreenGlance(id: "nextEvent", symbol: "calendar", text: countdown))
        }
        return items
    }

    /// The card stack's height, so a short panel is not padded with empty glass and a tall one is
    /// never clipped.
    public static func stackHeight(
        musicHeight: Double,
        showsCalendar: Bool,
        rowCount: Int,
        showsGlance: Bool
    ) -> Double {
        var height = musicHeight
        if showsGlance { height += 36 }
        if showsCalendar {
            height += 54 + Double(max(1, min(3, rowCount))) * 26
        }
        return height
    }

    private static func trimmed(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }
}
