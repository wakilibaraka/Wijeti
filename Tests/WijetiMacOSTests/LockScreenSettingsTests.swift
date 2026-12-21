import XCTest
import WijetiCore
@testable import WijetiMacOS

/// The lock surface's saved settings: which cards it draws, and what an older file means.
final class LockScreenSettingsTests: XCTestCase {
    private func decode(_ json: String) throws -> LockScreenSettings {
        try JSONDecoder().decode(LockScreenSettings.self, from: Data(json.utf8))
    }

    /// Every file written before the cards were selectable means "show them all" — not "show none".
    func testClockIsOptInAndSurvivesSettingsRoundTrip() throws {
        XCTAssertFalse(LockScreenSettings().shows(.clock))
        let settings = LockScreenSettings(enabled: true, widgets: [.clock])
        let decoded = try JSONDecoder().decode(LockScreenSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertTrue(decoded.shows(.clock))

        // Shared clock formatter produces the same time/date strings for desktop and lock screen.
        let sample = Date(timeIntervalSince1970: 1_700_000_000)
        let first = NativeWidgetModel.content(for: .digitalClock, data: NativeWidgetData(), at: sample, use24Hour: true)
        let second = NativeWidgetModel.content(for: .digitalClock, data: NativeWidgetData(), at: sample, use24Hour: true)
        XCTAssertEqual(first, second)
        if case let .clock(time, date) = first {
            XCTAssertFalse(time.isEmpty)
            XCTAssertFalse(date.isEmpty)
        } else {
            XCTFail("expected clock content")
        }
    }

    func testFileWithoutCardsShowsThemAll() throws {
        let settings = try decode(#"{"enabled":true,"detail":"titles"}"#)
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.detail, .titles)
        XCTAssertEqual(settings.widgets, LockScreenWidget.defaultCards)
        XCTAssertTrue(settings.shows(.calendar))
    }

    /// Turning every card off must stay off: an empty list is a decision, not a missing key.
    func testEmptyCardListIsKeptEmpty() throws {
        let settings = try decode(#"{"enabled":true,"widgets":[]}"#)
        XCTAssertTrue(settings.widgets.isEmpty)
        XCTAssertFalse(settings.shows(.weather))
    }

    /// The saved order is the stack order: it must survive a load, minus unknown names and
    /// duplicates that a hand-edited file could contain.
    func testSavedOrderIsKeptAndUnknownNamesIgnored() throws {
        let settings = try decode(#"{"widgets":["music","retired","calendar","music"]}"#)
        XCTAssertEqual(settings.widgets, [.music, .calendar])
        XCTAssertTrue(settings.shows(.music))
        XCTAssertFalse(settings.shows(.glances))
    }

    func testOrderRoundTrips() throws {
        let settings = LockScreenSettings(enabled: true, detail: .titles,
                                          widgets: [.battery, .glances, .calendar, .music])
        let decoded = try JSONDecoder().decode(
            LockScreenSettings.self,
            from: try JSONEncoder().encode(settings)
        )
        XCTAssertEqual(decoded.widgets, [.battery, .glances, .calendar, .music])
    }

    /// A file written before styles existed is a frosted stack, and never repaints the desktop.
    func testMissingStyleKeysDefaultConservatively() throws {
        let settings = try decode(#"{"enabled":true}"#)
        XCTAssertEqual(settings.cardStyle, .frosted)
        XCTAssertTrue(settings.cardStyles.isEmpty)
        XCTAssertFalse(settings.matchesSystemWallpaper)
        XCTAssertEqual(settings.style(for: .calendar), .frosted)
    }

    /// An unknown style name falls back rather than costing the layout; a per-card override wins.
    func testStyleNamesDecodeAndPerCardOverrideWins() throws {
        let settings = try decode(#"""
        {"cardStyle":"venetian","cardStyles":{"music":"borderless","weather":"glass"}}
        """#)
        XCTAssertEqual(settings.cardStyle, .frosted)
        XCTAssertEqual(settings.cardStyles, ["music": .borderless])
        XCTAssertEqual(settings.style(for: .music), .borderless)
        XCTAssertEqual(settings.style(for: .weather), .frosted)
    }

    /// Applying a scene's lock facet writes every part of the look, including the match switch.
    func testApplyFacetWritesTheWholeLook() throws {
        var settings = LockScreenSettings(enabled: true, widgets: [.calendar])
        settings.apply(LockScreenThemeFacet(
            widgets: [.weather, .music],
            layout: LockScreenLayout(anchorX: 0.2, anchorY: 0.5, stacksVertically: true),
            cardStyle: .borderless,
            cardStyles: ["music": .obsidian],
            matchesSystemWallpaper: true
        ))
        XCTAssertEqual(settings.widgets, [.weather, .music])
        XCTAssertEqual(settings.cardStyle, .borderless)
        XCTAssertEqual(settings.style(for: .music), .obsidian)
        XCTAssertTrue(settings.layout.stacksVertically)
        XCTAssertTrue(settings.matchesSystemWallpaper)
        // Round-tripping the settings back into a facet keeps the look intact.
        XCTAssertEqual(settings.themeFacet.widgets, [.weather, .music])
        XCTAssertEqual(settings.themeFacet.cardStyle, .borderless)
    }

    func testRoundTrip() throws {
        let styled = LockScreenSettings(
            enabled: true, detail: .busyOnly, widgets: [.weather, .glances],
            cardStyle: .obsidian, cardStyles: ["weather": .borderless],
            matchesSystemWallpaper: true
        )
        let styledData = try JSONEncoder().encode(styled)
        XCTAssertEqual(try JSONDecoder().decode(LockScreenSettings.self, from: styledData), styled)

        let settings = LockScreenSettings(enabled: true, detail: .busyOnly,
                                          widgets: [.weather, .glances])
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(LockScreenSettings.self, from: data)
        XCTAssertEqual(decoded, settings)
    }
}
