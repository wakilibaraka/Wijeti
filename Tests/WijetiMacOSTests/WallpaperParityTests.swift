import XCTest
@testable import WijetiCore
@testable import WijetiMacOS

final class WallpaperParityTests: XCTestCase {
    func testMoodLockedAtmosphereOverridesForecastAndClock() {
        XCTAssertNil(WallpaperMood.auto.lockedSky)
        let rainy = WallpaperMood.rainyEvening.resolve(weather: .clear, phase: .day)
        XCTAssertEqual(rainy.sky, .rain)
        XCTAssertEqual(rainy.phase, .golden)
        let storm = WallpaperMood.stormNight.resolve(weather: .clear, phase: .day)
        XCTAssertEqual(storm.sky, .storm)
        XCTAssertEqual(storm.phase, .night)
        let auto = WallpaperMood.auto.resolve(weather: .snow, phase: .dawn)
        XCTAssertEqual(auto.sky, .snow)
        XCTAssertEqual(auto.phase, .dawn)
    }

    func testTerrainCatalogRotatesScenesAcrossDisplays() {
        let scenes = TerrainMimicCatalog.scenes(for: .auto, cityName: "Nairobi", displayCount: 3)
        XCTAssertEqual(scenes.count, 3)
        XCTAssertEqual(Set(scenes).count, 3, "each display gets its own scene")
        let pinned = TerrainMimicCatalog.scenes(for: .mountain, displayCount: 2)
        XCTAssertEqual(pinned, [.mountain, .mountain])
    }

    func testEnvironmentProvidesDistinctSkyAndLayersForEveryScene() {
        for scene in WallpaperScene.allCases {
            let env = TerrainMimicCatalog.environment(scene: scene, phase: .night, sky: .clear)
            XCTAssertEqual(env.scene, scene)
            XCTAssertEqual(env.layers.count, 3)
            XCTAssertEqual(env.accent.count, 3)
        }
    }

    func testProcedureAtmosphereIsDeterministicForSameInputs() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let a = SkyAtmosphere.plan(phase: .night, sky: .clear, date: date, seed: 0)
        let b = SkyAtmosphere.plan(phase: .night, sky: .clear, date: date, seed: 0)
        XCTAssertEqual(a, b)
        XCTAssertGreaterThan(a.starOpacity, 0.5)
    }

    func testRendererProducesADesktopSizedImage() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let env = TerrainMimicCatalog.environment(scene: .mountain, phase: .golden, sky: .clear)
        let atmosphere = SkyAtmosphere.plan(phase: .golden, sky: .clear, date: date, seed: 1)
        let image = TerrainWallpaperRenderer.render(environment: env, atmosphere: atmosphere,
                                                   width: 320, height: 200, date: date)
        XCTAssertEqual(image?.width, 320)
        XCTAssertEqual(image?.height, 200)
    }

    func testWallpaperSettingsRoundTripMoodAndTerrain() throws {
        var settings = WallpaperSettings(mode: .both, mood: "rainyEvening", terrain: "forest", animate: true)
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(WallpaperSettings.self, from: data), settings)
        settings.mood = nil
        settings.terrain = nil
        settings.animate = false
        let plain = try JSONDecoder().decode(WallpaperSettings.self, from: try JSONEncoder().encode(settings))
        XCTAssertNil(plain.mood)
        XCTAssertNil(plain.terrain)
        XCTAssertFalse(plain.animate)
    }
}
