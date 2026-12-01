import Foundation

/// A holiday the lock surface can show even when no calendar feed supplies events.
///
/// The dates are computed locally, never fetched: fixed feasts and the movable Christian ones from
/// the Gregorian computus, and the Islamic ones from Foundation's Umm al-Qura calendar. An Islamic
/// date can differ by a day from a local sighting, so a row states the date it uses rather than
/// claiming an official announcement.
public struct HolidayOccurrence: Equatable, Sendable, Identifiable {
    public enum Tradition: String, CaseIterable, Sendable {
        case christian
        case muslim
    }

    public var id: String
    public var name: String
    public var tradition: Tradition
    /// Midnight, local time, on the day itself.
    public var start: Date
    /// Midnight on the following day: every holiday here is a single all-day occurrence.
    public var end: Date

    public init(id: String, name: String, tradition: Tradition, start: Date, end: Date) {
        self.id = id
        self.name = name
        self.tradition = tradition
        self.start = start
        self.end = end
    }
}

/// The holiday set Wijeti ships with: the Christian year and the Islamic year, both computable on
/// the machine, so the lock screen has something useful to say on a day with no events.
public enum HolidayCalendar {
    /// Every holiday that falls in the given Gregorian year, in calendar order.
    public static func occurrences(inYear year: Int, timeZone: TimeZone = .current) -> [HolidayOccurrence] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var results: [HolidayOccurrence] = []

        func record(_ name: String, _ tradition: HolidayOccurrence.Tradition, at date: Date) {
            let start = calendar.startOfDay(for: date)
            guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return }
            results.append(HolidayOccurrence(
                id: identifier(name: name, tradition: tradition, start: start, calendar: calendar),
                name: name,
                tradition: tradition,
                start: start,
                end: end
            ))
        }

        func add(_ name: String, _ tradition: HolidayOccurrence.Tradition, month: Int, day: Int) {
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day))
            else { return }
            record(name, tradition, at: date)
        }

        // Fixed Christian feasts.
        add("Epiphany", .christian, month: 1, day: 6)
        add("Assumption Day", .christian, month: 8, day: 15)
        add("All Saints' Day", .christian, month: 11, day: 1)
        add("Immaculate Conception", .christian, month: 12, day: 8)
        add("Christmas Day", .christian, month: 12, day: 25)

        // The movable ones hang off Easter by a fixed number of days.
        if let easter = easterSunday(year: year, calendar: calendar) {
            let movable: [(String, Int)] = [
                ("Good Friday", -2),
                ("Easter Sunday", 0),
                ("Ascension Day", 39),
                ("Pentecost", 49),
            ]
            for (name, offset) in movable {
                guard let date = calendar.date(byAdding: .day, value: offset, to: easter) else { continue }
                record(name, .christian, at: date)
            }
        }

        results.append(contentsOf: islamicOccurrences(inYear: year, timeZone: timeZone))
        return results.sorted { $0.start < $1.start }
    }

    /// Holidays that have not ended and start within `days` of `now`, soonest first.
    public static func upcoming(
        from now: Date,
        days: Int = 60,
        timeZone: TimeZone = .current
    ) -> [HolidayOccurrence] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        let cutoff = calendar.date(byAdding: .day, value: max(1, days), to: today) ?? today
        let year = calendar.component(.year, from: now)
        // Two Gregorian years, because the window can straddle New Year.
        let all = occurrences(inYear: year, timeZone: timeZone)
            + occurrences(inYear: year + 1, timeZone: timeZone)
        return all
            .filter { $0.end > now && $0.start <= cutoff }
            .sorted { $0.start < $1.start }
    }

    /// The holiday list as lock-card rows, ready to merge with event rows.
    ///
    /// Countdowns read "Today" and "Tomorrow" rather than the event policy's "Now": a holiday is a
    /// whole day, not an appointment happening at this minute.
    public static func rows(
        from now: Date,
        days: Int = 60,
        limit: Int = 3,
        timeZone: TimeZone = .current
    ) -> [LockScreenRow] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        return upcoming(from: now, days: days, timeZone: timeZone)
            .prefix(limit)
            .map { holiday in
                let day = calendar.startOfDay(for: holiday.start)
                let distance = calendar.dateComponents([.day], from: today, to: day).day ?? 0
                let countdown: String
                switch distance {
                case 0: countdown = "Today"
                case 1: countdown = "Tomorrow"
                default: countdown = "\(distance)d"
                }
                return LockScreenRow(
                    id: holiday.id,
                    title: holiday.name,
                    timeLabel: "",
                    countdownLabel: countdown,
                    isOngoing: distance == 0,
                    colorRGB: color(for: holiday.tradition),
                    start: holiday.start.timeIntervalSince1970
                )
            }
    }

    /// Christian Easter in the Gregorian calendar (anonymous computus).
    public static func easterSunday(year: Int, timeZone: TimeZone = .current) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return easterSunday(year: year, calendar: calendar)
    }

    // MARK: - Internals

    /// Distinct and stable: one holiday, one day, one row.
    private static func identifier(
        name: String,
        tradition: HolidayOccurrence.Tradition,
        start: Date,
        calendar: Calendar
    ) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: start)
        let day = String(format: "%04d-%02d-%02d",
                         parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let slug = name.lowercased().replacingOccurrences(of: " ", with: "-")
        return "holiday:\(tradition.rawValue):\(slug):\(day)"
    }

    private static func easterSunday(year: Int, calendar: Calendar) -> Date? {
        let a = year % 19
        let b = year / 100
        let c = year % 100
        let d = b / 4
        let e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4
        let k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = ((h + l - 7 * m + 114) % 31) + 1
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    /// The Islamic holidays whose Gregorian date lands in `year`.
    ///
    /// A Gregorian year covers parts of two Hijri years, so both are asked and only the dates that
    /// fall inside the requested year are kept.
    private static func islamicOccurrences(inYear year: Int, timeZone: TimeZone) -> [HolidayOccurrence] {
        var islamic = Calendar(identifier: .islamicUmmAlQura)
        islamic.timeZone = timeZone
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        guard let january = gregorian.date(from: DateComponents(year: year, month: 1, day: 1)),
              let december = gregorian.date(from: DateComponents(year: year, month: 12, day: 31))
        else { return [] }

        let firstHijriYear = islamic.component(.year, from: january)
        let lastHijriYear = islamic.component(.year, from: december)
        guard firstHijriYear <= lastHijriYear else { return [] }

        let named: [(String, Int, Int)] = [
            ("Islamic New Year", 1, 1),
            ("Ashura", 1, 10),
            ("Mawlid an-Nabi", 3, 12),
            ("Ramadan begins", 9, 1),
            ("Eid al-Fitr", 10, 1),
            ("Day of Arafah", 12, 9),
            ("Eid al-Adha", 12, 10),
        ]

        var results: [HolidayOccurrence] = []
        for hijriYear in firstHijriYear...lastHijriYear {
            for (name, month, day) in named {
                guard let date = islamic.date(from: DateComponents(year: hijriYear, month: month, day: day)),
                      gregorian.component(.year, from: date) == year,
                      let end = gregorian.date(byAdding: .day, value: 1,
                                               to: gregorian.startOfDay(for: date))
                else { continue }
                results.append(HolidayOccurrence(
                    id: identifier(name: name, tradition: .muslim,
                                   start: gregorian.startOfDay(for: date), calendar: gregorian),
                    name: name,
                    tradition: .muslim,
                    start: gregorian.startOfDay(for: date),
                    end: end
                ))
            }
        }
        return results
    }

    private static func color(for tradition: HolidayOccurrence.Tradition) -> [Double] {
        switch tradition {
        case .christian: return [0.95, 0.80, 0.40]   // gold
        case .muslim: return [0.30, 0.80, 0.55]      // green
        }
    }
}
