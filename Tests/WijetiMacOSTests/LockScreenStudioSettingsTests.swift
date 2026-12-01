import XCTest
import WijetiCore
@testable import WijetiMacOS

/// What the studio saves, and what happens to a layout edited by hand.
final class LockScreenStudioSettingsTests: XCTestCase {
    private func decode(_ json: String) throws -> LockScreenSettings {
        try JSONDecoder().decode(LockScreenSettings.self, from: Data(json.utf8))
    }

    func testFileWithoutALayoutOpensAtTheDefaultPlacement() throws {
        let settings = try decode(#"{"enabled":true,"widgets":["calendar"]}"#)
        XCTAssertEqual(settings.layout, LockScreenLayout())
    }

    func testHandEditedLayoutIsClampedOnLoad() throws {
        let settings = try decode(#"{"layout":{"anchorX":9,"anchorY":-4,"scale":6}}"#)
        XCTAssertEqual(settings.layout.anchorX, LockScreenLayout.Limits.anchorX.upperBound, accuracy: 0.0001)
        XCTAssertEqual(settings.layout.anchorY, LockScreenLayout.Limits.anchorY.lowerBound, accuracy: 0.0001)
        XCTAssertEqual(settings.layout.scale, LockScreenLayout.Limits.scale.upperBound, accuracy: 0.0001)
    }

    func testLayoutAndCardsRoundTrip() throws {
        var settings = LockScreenSettings()
        settings.widgets = [.calendar, .battery]
        settings.layout = LockScreenLayout(anchorX: 0.3, anchorY: 0.44, scale: 1.05,
                                           spacing: 16, stacksVertically: true)
        let decoded = try JSONDecoder().decode(
            LockScreenSettings.self,
            from: try JSONEncoder().encode(settings)
        )
        XCTAssertEqual(decoded, settings)
    }

    /// The store is what the studio's commit path writes, so a save must be readable by the loader.
    func testStoreSavesWhatItLoads() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-layout-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LockScreenSettingsStore(url: directory.appendingPathComponent("LockScreen.json"))
        var settings = LockScreenSettings(enabled: true, detail: .titles, widgets: [.weather],
                                          layout: LockScreenLayout(anchorX: 0.7, anchorY: 0.6))
        settings.layout.stacksVertically = true
        try store.save(settings)
        XCTAssertEqual(store.load(), settings)
    }
}
