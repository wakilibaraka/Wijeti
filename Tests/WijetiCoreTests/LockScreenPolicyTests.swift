import XCTest
@testable import WijetiCore

final class LockScreenPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func event(_ id: String, title: String, startOffset: TimeInterval, duration: TimeInterval = 3600,
                       isAllDay: Bool = false) -> CalendarEventSnapshot {
        CalendarEventSnapshot(
            id: id,
            title: title,
            start: now.timeIntervalSince1970 + startOffset,
            end: now.timeIntervalSince1970 + startOffset + duration,
            isAllDay: isAllDay,
            colorRGB: [1, 0, 0]
        )
    }

    func testRowsKeepUpcomingEventsSoonestFirst() {
        let events = [
            event("late", title: "Retro", startOffset: 7200),
            event("ended", title: "Standup", startOffset: -7200, duration: 600),
            event("soon", title: "Lunch", startOffset: 1800),
        ]
        let rows = LockScreenPolicy.rows(from: events, now: now, detail: .titles)
        XCTAssertEqual(rows.map(\.id), ["soon", "late"])
    }

    func testRowsAreCappedAndOngoingEventsReadNow() {
        let events = (0..<5).map { event("e\($0)", title: "Event \($0)", startOffset: Double($0) * 600) }
        let ongoing = event("now", title: "Call", startOffset: -600, duration: 3600)
        let rows = LockScreenPolicy.rows(from: events + [ongoing], now: now, detail: .titles, limit: 3)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows.first?.id, "now")
        XCTAssertTrue(rows.first?.isOngoing ?? false)
        XCTAssertEqual(rows.first?.countdownLabel, "Now")
    }

    func testPrivateDetailReplacesTitlesEvenIfTheDataSourceDidNot() {
        let rows = LockScreenPolicy.rows(from: [event("e1", title: "Board meeting", startOffset: 900)],
                                         now: now, detail: .busyOnly)
        XCTAssertEqual(rows.first?.title, "Busy")
    }

    func testAllDayEventsHaveNoTimeOrCountdown() {
        let rows = LockScreenPolicy.rows(from: [event("a", title: "Holiday", startOffset: 0, isAllDay: true)],
                                         now: now, detail: .titles)
        XCTAssertEqual(rows.first?.timeLabel, "")
        XCTAssertNil(rows.first?.countdownLabel)
    }

    func testCountdownWording() {
        let start = now.timeIntervalSince1970
        XCTAssertEqual(LockScreenPolicy.countdown(from: start + 300, to: start + 3900, now: now), "5m")
        XCTAssertEqual(LockScreenPolicy.countdown(from: start + 3600, to: start + 7200, now: now), "1h")
        XCTAssertEqual(LockScreenPolicy.countdown(from: start + 3900, to: start + 7500, now: now), "1h 5m")
        XCTAssertEqual(LockScreenPolicy.countdown(from: start + 3 * 86400, to: start + 4 * 86400, now: now), "3d")
        XCTAssertEqual(LockScreenPolicy.countdown(from: start - 60, to: start + 600, now: now), "Now")
        XCTAssertNil(LockScreenPolicy.countdown(from: start - 7200, to: start - 60, now: now))
    }

    func testGlancesOrderFocusWeatherNext() {
        let shared = SharedData(
            weather: WeatherSnapshot(temperatureCelsius: 21.4, symbol: "cloud.fill"),
            calendarEvents: [event("e1", title: "Standup", startOffset: 900)]
        )
        let glances = LockScreenPolicy.glances(shared: shared, now: now, focusRemaining: "42m")
        XCTAssertEqual(glances.map(\.id), ["focus", "weather", "nextEvent"])
        XCTAssertEqual(glances[1].text, "21°")
        XCTAssertEqual(glances[2].text, "15m")
    }

    func testGlancesSkipMissingData() {
        XCTAssertTrue(LockScreenPolicy.glances(shared: SharedData(), now: now).isEmpty)
    }

    func testStackHeightBudgetsRows() {
        XCTAssertEqual(LockScreenPolicy.stackHeight(musicHeight: 80, showsCalendar: false, rowCount: 0,
                                                    showsGlance: false), 80)
        XCTAssertEqual(LockScreenPolicy.stackHeight(musicHeight: 80, showsCalendar: true, rowCount: 2,
                                                    showsGlance: true), 80 + 36 + 54 + 52)
        // More rows than fit are clamped to three.
        XCTAssertEqual(LockScreenPolicy.stackHeight(musicHeight: 0, showsCalendar: true, rowCount: 9,
                                                    showsGlance: false), 54 + 78)
    }
}
