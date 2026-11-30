import XCTest
import WijetiCore
@testable import WijetiMacOS

/// The lock surface's saved settings: which cards it draws, and what an older file means.
final class LockScreenSettingsTests: XCTestCase {
    private func decode(_ json: String) throws -> LockScreenSettings {
        try JSONDecoder().decode(LockScreenSettings.self, from: Data(json.utf8))
    }

    /// Every file written before the cards were selectable means "show them all" — not "show none".
    func testFileWithoutCardsShowsThemAll() throws {
        let settings = try decode(#"{"enabled":true,"detail":"titles"}"#)
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.detail, .titles)
        XCTAssertEqual(settings.widgets, LockScreenWidget.allCases)
        XCTAssertTrue(settings.shows(.calendar))
    }

    /// Turning every card off must stay off: an empty list is a decision, not a missing key.
    func testEmptyCardListIsKeptEmpty() throws {
        let settings = try decode(#"{"enabled":true,"widgets":[]}"#)
        XCTAssertTrue(settings.widgets.isEmpty)
        XCTAssertFalse(settings.shows(.weather))
    }

    /// Saved order follows the canonical order, so ticking boxes does not rewrite the file each time.
    func testSavedCardsAreReorderedAndUnknownNamesIgnored() throws {
        let settings = try decode(#"{"widgets":["music","retired","calendar"]}"#)
        XCTAssertEqual(settings.widgets, [.calendar, .music])
        XCTAssertTrue(settings.shows(.music))
        XCTAssertFalse(settings.shows(.glances))
    }

    func testRoundTrip() throws {
        let settings = LockScreenSettings(enabled: true, detail: .busyOnly,
                                          widgets: [.weather, .glances])
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(LockScreenSettings.self, from: data)
        XCTAssertEqual(decoded, settings)
    }
}
