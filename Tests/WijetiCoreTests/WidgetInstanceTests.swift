import XCTest
@testable import WijetiCore

final class WidgetInstanceTests: XCTestCase {
    func testRegistrationMigratesLegacyGeometryOnceAndPersistsDuplicateIndependently() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("layout.json")
        let store = WidgetLayoutStore(url: url)
        var geometry = WidgetGeometry(frame: CGRect(x: 20, y: 30, width: 100, height: 80))
        geometry.isLocked = true
        XCTAssertTrue(store.set(geometry, for: "weather", display: "left", displayFrame: .zero))

        let primary = WidgetInstance(kind: .weather, sourceWidgetID: "WeatherNow")
        var copy = primary.duplicate()
        copy.city = "Rome"
        store.register(primary)
        XCTAssertTrue(store.saveInstance(copy))

        let reloaded = WidgetLayoutStore(url: url)
        reloaded.register(primary)
        XCTAssertEqual(reloaded.geometry(for: primary.id, display: "left"), geometry)
        XCTAssertNil(reloaded.geometry(for: "weather", display: "left"))
        XCTAssertNil(reloaded.geometry(for: copy.id, display: "left"))
        XCTAssertEqual(reloaded.document.instances[copy.id]?.city, "Rome")
        XCTAssertNil(reloaded.document.instances[primary.id]?.city)
    }

    func testMonitorSceneActivatesOneDisplayAndSurvivesWholeMacDefaults() throws {
        let local = WholeMacScenePreset.builtIn[0]
        let global = WholeMacScenePreset.builtIn[1]
        var settings = DepthWallpaperSettings()
        settings.apply(local, toDisplay: "left")

        XCTAssertTrue(settings.isEnabled(onDisplay: "left"))
        XCTAssertFalse(settings.isEnabled(onDisplay: "right"))
        settings.isEnabled = true
        settings.activePackID = global.packId
        settings.phaseOverride = .sunset
        settings.scrubberMinutes = global.minutes

        let decoded = try JSONDecoder().decode(DepthWallpaperSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.preset(forDisplayUUID: "left"), local)
        XCTAssertNil(decoded.preset(forDisplayUUID: "right"))
        XCTAssertEqual(decoded.packID(forDisplayUUID: "left"), local.packId)
        XCTAssertEqual(decoded.packID(forDisplayUUID: "right"), global.packId)
    }
}
