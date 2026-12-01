import XCTest
@testable import WijetiCore

/// The lock cards' placement: what the studio may save, and what an old or hand-edited file means.
final class LockScreenLayoutTests: XCTestCase {
    func testClampPullsEverythingInsideItsLimits() {
        let wild = LockScreenLayout(anchorX: -3, anchorY: 9, scale: 4, spacing: 0, stacksVertically: true)
        let clamped = wild.clamped()
        XCTAssertEqual(clamped.anchorX, LockScreenLayout.Limits.anchorX.lowerBound, accuracy: 0.0001)
        XCTAssertEqual(clamped.anchorY, LockScreenLayout.Limits.anchorY.upperBound, accuracy: 0.0001)
        XCTAssertEqual(clamped.scale, LockScreenLayout.Limits.scale.upperBound, accuracy: 0.0001)
        XCTAssertEqual(clamped.spacing, LockScreenLayout.Limits.spacing.lowerBound, accuracy: 0.0001)
        XCTAssertTrue(clamped.stacksVertically)
    }

    /// The clock sits at the top and the password field at the bottom, so neither edge is usable.
    func testClampKeepsTheStackClearOfTheClockAndTheField() {
        let top = LockScreenLayout(anchorX: 0.5, anchorY: 0).clamped()
        let bottom = LockScreenLayout(anchorX: 0.5, anchorY: 1).clamped()
        XCTAssertGreaterThan(top.anchorY, 0.1)
        XCTAssertLessThan(bottom.anchorY, 0.85)
    }

    func testClampedLayoutIsUnchangedByASecondClamp() {
        let once = LockScreenLayout(anchorX: 0.97, anchorY: 0.02, scale: 0.1).clamped()
        XCTAssertEqual(once, once.clamped())
    }

    /// Files written before the studio existed have no layout key at all.
    func testDecodingFillsMissingKeysFromTheDefault() throws {
        let layout = try JSONDecoder().decode(
            LockScreenLayout.self,
            from: Data(#"{"anchorX":0.4}"#.utf8)
        )
        XCTAssertEqual(layout.anchorX, 0.4, accuracy: 0.0001)
        XCTAssertEqual(layout.anchorY, 0.5, accuracy: 0.0001)
        XCTAssertEqual(layout.scale, 1, accuracy: 0.0001)
        XCTAssertEqual(layout.spacing, 12, accuracy: 0.0001)
        XCTAssertFalse(layout.stacksVertically)
    }

    func testRoundTrip() throws {
        let layout = LockScreenLayout(anchorX: 0.22, anchorY: 0.5, scale: 0.9,
                                      spacing: 9, stacksVertically: true)
        let data = try JSONEncoder().encode(layout)
        XCTAssertEqual(try JSONDecoder().decode(LockScreenLayout.self, from: data), layout)
    }

    func testEveryPlacePresetIsInsideTheLimitsAndDistinct() {
        XCTAssertEqual(LockScreenLayoutPreset.all.count, 5)
        for preset in LockScreenLayoutPreset.all {
            XCTAssertEqual(preset.layout, preset.layout.clamped(), preset.id)
        }
        let anchors = Set(LockScreenLayoutPreset.all.map { "\($0.layout.anchorX),\($0.layout.anchorY)" })
        XCTAssertEqual(anchors.count, LockScreenLayoutPreset.all.count)
    }

    func testEveryCardPresetShowsSomethingAndStaysInsideTheLimits() {
        for preset in LockScreenPreset.all {
            XCTAssertFalse(preset.widgets.isEmpty, preset.id)
            XCTAssertEqual(preset.layout, preset.layout.clamped(), preset.id)
            XCTAssertEqual(Set(preset.orderedWidgets), Set(preset.widgets), preset.id)
        }
    }

    /// The order a preset lists its cards in is the order they stack, so it comes back unchanged.
    func testPresetWidgetsKeepTheOrderTheyAreListedIn() {
        let preset = LockScreenPreset(
            id: "test", title: "Test", detail: "",
            widgets: [.music, .calendar, .weather, .music],
            layout: LockScreenLayout()
        )
        XCTAssertEqual(preset.orderedWidgets, [.music, .calendar, .weather], "duplicates dropped")
    }

    /// A holiday is a day, not a time; the countdown card should skip it when anything else is on.
    func testNextEventPrefersRealEventsOverHolidays() {
        let holiday = LockScreenRow(id: "holiday:christmas", title: "Christmas Day", timeLabel: "All day",
                                    countdownLabel: "24d", isOngoing: false, colorRGB: [1, 1, 1])
        let event = LockScreenRow(id: "event:1", title: "Standup", timeLabel: "9:30",
                                  countdownLabel: "in 12m", isOngoing: false, colorRGB: [0, 0.5, 1])
        XCTAssertEqual(LockScreenSnapshot.nextEvent(in: [holiday, event])?.id, "event:1")
        XCTAssertEqual(LockScreenSnapshot.nextEvent(in: [holiday])?.id, "holiday:christmas")
        XCTAssertNil(LockScreenSnapshot.nextEvent(in: []))
    }

    /// The battery card must not draw without a reading — a desktop Mac has no battery.
    func testBatteryCardHasNothingToShowWithoutAReading() {
        let snapshot = LockScreenSnapshot()
        XCTAssertNil(snapshot.battery)
    }
}
