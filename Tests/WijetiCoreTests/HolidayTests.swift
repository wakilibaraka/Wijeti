import XCTest
@testable import WijetiCore

/// The holidays the lock calendar card carries when no feed supplies events.
final class HolidayTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func day(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    func testChristmasCountsDownInDays() {
        let rows = HolidayCalendar.rows(from: date(2026, 12, 1), days: 60, timeZone: utc)
        let christmas = rows.first { $0.title == "Christmas Day" }
        XCTAssertNotNil(christmas)
        XCTAssertEqual(christmas?.countdownLabel, "24d")
        XCTAssertEqual(christmas?.timeLabel, "")
        XCTAssertEqual(christmas?.isOngoing, false)
    }

    /// Easter is the anchor for the movable feasts, so a wrong computus moves four of them.
    func testMovableFeastsFollowEaster() {
        let easter = HolidayCalendar.easterSunday(year: 2027, timeZone: utc)
        XCTAssertEqual(day(easter ?? .distantPast), "2027-03-28")

        let year = HolidayCalendar.occurrences(inYear: 2027, timeZone: utc)
        func title(on expected: String) -> String? {
            year.first { day($0.start) == expected }?.name
        }
        XCTAssertEqual(title(on: "2027-03-26"), "Good Friday")
        XCTAssertEqual(title(on: "2027-03-28"), "Easter Sunday")
        XCTAssertEqual(title(on: "2027-05-06"), "Ascension Day")
        XCTAssertEqual(title(on: "2027-05-16"), "Pentecost")
    }

    func testBothTraditionsAreRepresented() {
        let year = HolidayCalendar.occurrences(inYear: 2026, timeZone: utc)
        XCTAssertTrue(year.contains { $0.tradition == .christian })
        XCTAssertTrue(year.contains { $0.tradition == .muslim })
        // Islamic dates drift back about eleven days a year, so they must be inside this year.
        for holiday in year where holiday.tradition == .muslim {
            XCTAssertTrue(day(holiday.start).hasPrefix("2026"), "\(holiday.name) left its year")
        }
    }

    func testTodayAndTomorrowWording() {
        let rows = HolidayCalendar.rows(from: date(2026, 12, 25, hour: 0), days: 60, timeZone: utc)
        XCTAssertEqual(rows.first { $0.title == "Christmas Day" }?.countdownLabel, "Today")
        XCTAssertEqual(rows.first { $0.title == "Christmas Day" }?.isOngoing, true)
    }

    func testPastHolidaysDropOutOfTheWindow() {
        let rows = HolidayCalendar.rows(from: date(2026, 12, 26), days: 60, timeZone: utc)
        XCTAssertFalse(rows.contains { $0.title == "Christmas Day" })
    }

    /// A holiday is not private information: busy-only redacts events, never a public feast.
    func testHolidayNamesSurviveBusyOnlyAndMergeInTimeOrder() {
        let now = date(2026, 12, 1)
        let event = CalendarEventSnapshot(
            id: "e1",
            title: "Board meeting",
            start: date(2026, 12, 2).timeIntervalSince1970,
            end: date(2026, 12, 2, hour: 13).timeIntervalSince1970,
            isAllDay: false,
            colorRGB: [1, 0, 0]
        )
        let events = LockScreenPolicy.rows(from: [event], now: now, detail: .busyOnly)
        XCTAssertEqual(events.first?.title, "Busy")

        let merged = LockScreenPolicy.merging(
            events,
            with: HolidayCalendar.rows(from: now, days: 60, timeZone: utc),
            limit: 3
        )
        XCTAssertEqual(merged.first?.title, "Busy", "the meeting is tomorrow, before Christmas")
        XCTAssertTrue(merged.contains { $0.title == "Christmas Day" })
        XCTAssertEqual(merged.map(\.start), merged.map(\.start).sorted())
    }

    func testMergeIsCapped() {
        let now = date(2026, 12, 20)
        let events = (0..<5).map { index in
            CalendarEventSnapshot(
                id: "e\(index)",
                title: "Event \(index)",
                start: date(2026, 12, 21 + index).timeIntervalSince1970,
                end: date(2026, 12, 21 + index, hour: 13).timeIntervalSince1970,
                isAllDay: false,
                colorRGB: [0, 0, 1]
            )
        }
        let rows = LockScreenPolicy.rows(from: events, now: now, detail: .titles)
        let merged = LockScreenPolicy.merging(
            rows,
            with: HolidayCalendar.rows(from: now, days: 60, timeZone: utc),
            limit: 3
        )
        XCTAssertEqual(merged.count, 3)
    }
}
