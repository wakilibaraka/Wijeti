import XCTest
@testable import WijetiCore

final class WallpaperPlanTests: XCTestCase {
    private func utc(_ iso: String) -> Date {
        let formatter = ISO8601DateFormatter()
        return formatter.date(from: iso)!
    }

    // MARK: Solar phases

    func testPhaseFollowsTheSunNotTheClock() {
        // Nairobi, 36.82°E: solar noon is about 09:30 UTC, so 09:00 UTC is high sun.
        XCTAssertEqual(SolarClock.phase(at: utc("2026-06-21T09:00:00Z"), latitude: -1.29, longitude: 36.82), .day)
        // 00:30 UTC = 03:30 local: the sun is well below the horizon.
        XCTAssertEqual(SolarClock.phase(at: utc("2026-06-21T00:30:00Z"), latitude: -1.29, longitude: 36.82), .night)
    }

    func testMorningReadsDawnAndEveningReadsGoldenOrDusk() {
        // 04:00 UTC = 07:00 local, just after sunrise in Nairobi in June.
        XCTAssertEqual(SolarClock.phase(at: utc("2026-06-21T04:00:00Z"), latitude: -1.29, longitude: 36.82), .dawn)
        // 16:00 UTC = 19:00 local, sun going down.
        let evening = SolarClock.phase(at: utc("2026-06-21T16:00:00Z"), latitude: -1.29, longitude: 36.82)
        XCTAssertTrue([.golden, .dusk, .night].contains(evening), "evening read as \(evening)")
    }

    func testAltitudeIsBelowHorizonAtMidnightAndUpAtNoon() {
        let midnight = SolarClock.altitude(at: utc("2026-06-21T00:00:00Z"), latitude: 51.5, longitude: -0.12)
        let noon = SolarClock.altitude(at: utc("2026-06-21T12:00:00Z"), latitude: 51.5, longitude: -0.12)
        XCTAssertLessThan(midnight, 0)
        XCTAssertGreaterThan(noon, 50)
    }

    func testNextBoundaryIsAheadAndChangesPhase() {
        let start = utc("2026-06-21T12:00:00Z")
        let boundary = SolarClock.nextBoundary(after: start, latitude: -1.29, longitude: 36.82)
        let next = try? XCTUnwrap(boundary)
        XCTAssertNotNil(next)
        guard let next else { return }
        XCTAssertGreaterThan(next, start)
        XCTAssertLessThanOrEqual(next.timeIntervalSince(start), 24 * 60 * 60)
        XCTAssertNotEqual(SolarClock.phase(at: next, latitude: -1.29, longitude: 36.82),
                          SolarClock.phase(at: start, latitude: -1.29, longitude: 36.82))
    }

    func testPolarDayHasNoBoundary() {
        // Midsummer above the Arctic circle: one phase all day, so no timer to arm.
        XCTAssertNil(SolarClock.nextBoundary(after: utc("2026-06-21T12:00:00Z"), latitude: 78, longitude: 15))
    }

    // MARK: Pack rules

    func testTimeModeUsesThePhasePicture() {
        let pack = WallpaperPack(fileNames: ["dawn.jpg", "day.jpg", "night.jpg", "default.jpg"])
        XCTAssertEqual(pack.fileName(for: .time, phase: .day, condition: nil), "day.jpg")
        XCTAssertEqual(pack.fileName(for: .time, phase: .golden, condition: nil), nil)
    }

    func testWeatherModeFallsBackToDefault() {
        let pack = WallpaperPack(fileNames: ["rain.jpg", "default.jpg"])
        XCTAssertEqual(pack.fileName(for: .weather, phase: .day, condition: .rain), "rain.jpg")
        XCTAssertEqual(pack.fileName(for: .weather, phase: .day, condition: .snow), "default.jpg")
        XCTAssertEqual(pack.fileName(for: .weather, phase: .day, condition: nil), "default.jpg")
    }

    func testBothPrefersThePhaseThenTheSky() {
        let full = WallpaperPack(fileNames: ["day.jpg", "rain.jpg", "default.jpg"])
        XCTAssertEqual(full.fileName(for: .both, phase: .day, condition: .rain), "day.jpg")
        let phaseOnly = WallpaperPack(fileNames: ["rain.jpg", "default.jpg"])
        XCTAssertEqual(phaseOnly.fileName(for: .both, phase: .day, condition: .rain), "rain.jpg")
        let bare = WallpaperPack(fileNames: ["default.jpg"])
        XCTAssertEqual(bare.fileName(for: .both, phase: .day, condition: nil), "default.jpg")
    }

    func testOffTouchesNothing() {
        let pack = WallpaperPack(fileNames: ["day.jpg", "default.jpg"])
        XCTAssertNil(pack.fileName(for: .off, phase: .day, condition: .clear))
        XCTAssertFalse(WallpaperMode.off.isActive)
    }

    func testConditionMapsFromPublishedWording() {
        XCTAssertEqual(WeatherCondition(published: "Partly cloudy"), .cloudy)
        XCTAssertEqual(WeatherCondition(published: "Thunderstorm"), .storm)
        XCTAssertEqual(WeatherCondition(published: "Light drizzle"), .rain)
        XCTAssertEqual(WeatherCondition(published: "Clear"), .clear)
        XCTAssertNil(WeatherCondition(published: "Unseasonably warm"))
        XCTAssertNil(WeatherCondition(published: nil))
    }

    // MARK: Settings

    func testUnknownModeReadsAsOff() throws {
        let json = #"{"mode":"screensaver","folderPath":"/tmp/pack"}"#
        let settings = try JSONDecoder().decode(WallpaperSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.mode, .off)
        XCTAssertEqual(settings.folderPath, "/tmp/pack")
    }

    func testSettingsStoreRoundTripsAndUpdates() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wallpaper-settings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WallpaperSettingsStore(url: directory.appendingPathComponent("Wallpaper.json"))
        XCTAssertEqual(store.load(), WallpaperSettings())

        var expected = WallpaperSettings(mode: .time, folderPath: "/tmp/pack", latitude: -1.29,
                                         longitude: 36.82, phaseOverride: nil, conditionOverride: .rain)
        try store.save(expected)
        XCTAssertEqual(store.load(), expected)

        expected.mode = .both
        let updated = try store.update { $0.mode = .both }
        XCTAssertEqual(updated.mode, .both)
        XCTAssertEqual(store.load(), expected)
    }

    // MARK: Capture and hand-off

    func testFirstCaptureWins() {
        var capture = WallpaperCapture()
        capture.capture(displayUUID: "A1", url: "file:///users/me/sea.jpg")
        capture.capture(displayUUID: "A1", url: "file:///tmp/wijeti-painted.jpg")
        XCTAssertEqual(capture.originalURLsByDisplayUUID["A1"], "file:///users/me/sea.jpg")
    }

    func testAdoptingAReleasedHandoffReplacesNothingTheUserOwned() {
        var capture = WallpaperCapture(originalURLsByDisplayUUID: ["A1": "file:///old.jpg"])
        let handoff = WallpaperHandoff(
            phase: .released,
            originalURLsByDisplayUUID: ["A1": "file:///old.jpg", "B2": "file:///second-display.jpg"],
            changedAt: 1
        )
        XCTAssertEqual(capture.adopt(from: handoff), ["B2"])
        XCTAssertEqual(capture.originalURLsByDisplayUUID.count, 2)
    }

    func testIdleHandoffTeachesNothing() {
        var capture = WallpaperCapture()
        let idle = WallpaperHandoff(phase: .idle, originalURLsByDisplayUUID: ["A1": "file:///x.jpg"], changedAt: 1)
        XCTAssertTrue(capture.adopt(from: idle).isEmpty)
        XCTAssertTrue(capture.isEmpty)
    }

    func testCaptureBackupRestoresWhenTheOriginalFileDisappears() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wallpaper-capture-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = directory.appendingPathComponent("user-photo.png")
        try Data("original-image".utf8).write(to: original)
        let store = WallpaperCaptureStore(url: directory.appendingPathComponent("Capture.json"))
        var capture = WallpaperCapture()
        capture.capture(displayUUID: "A1", url: original.absoluteString)
        try store.save(capture)

        XCTAssertEqual(store.resolvedURL(forDisplayUUID: "A1", in: capture), original)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.backupURL(forDisplayUUID: "A1", originalURL: original).path))

        try FileManager.default.removeItem(at: original)
        let restored = try XCTUnwrap(store.resolvedURL(forDisplayUUID: "A1", in: capture))
        XCTAssertEqual(restored, store.backupURL(forDisplayUUID: "A1", originalURL: original))
        XCTAssertEqual(try Data(contentsOf: restored), Data("original-image".utf8))

        var missing = WallpaperCapture()
        missing.capture(displayUUID: "B2", url: "file:///tmp/does-not-exist-\(UUID().uuidString).jpg")
        XCTAssertNil(store.resolvedURL(forDisplayUUID: "B2", in: missing),
                     "no original and no verified backup must report failure instead of guessing")
    }

    func testSystemFallbackUsesAnExistingCandidate() {
        let candidates = WallpaperCaptureStore.systemFallbackCandidates
        let fallback = WallpaperCaptureStore.existingSystemFallbackURL { $0 == candidates.last }
        XCTAssertEqual(fallback?.path, candidates.last)
        XCTAssertNil(WallpaperCaptureStore.existingSystemFallbackURL { _ in false })
    }

    func testCaptureStoreRoundTrips() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wallpaper-capture-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WallpaperCaptureStore(url: directory.appendingPathComponent("Capture.json"))
        var capture = WallpaperCapture()
        capture.capture(displayUUID: "A1", url: "file:///one.jpg")
        try store.save(capture)
        XCTAssertEqual(store.load(), capture)
        XCTAssertEqual(store.load().urls(forDisplayUUID: "A1")?.lastPathComponent, "one.jpg")
    }

    func testReleaseOriginalAllowsRecapturingWithoutLosingSceneOrder() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wallpaper-release-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let first = directory.appendingPathComponent("first.jpg")
        let second = directory.appendingPathComponent("second.jpg")
        try Data("first".utf8).write(to: first)
        try Data("second".utf8).write(to: second)

        let store = WallpaperCaptureStore(url: directory.appendingPathComponent("Capture.json"))
        var capture = WallpaperCapture()
        capture.registerSceneDisplays(["A1", "B2"])
        capture.capture(displayUUID: "A1", url: first.absoluteString)
        try store.save(capture)

        store.removeBackup(forDisplayUUID: "A1", originalURL: first)
        capture.releaseOriginal(forDisplayUUID: "A1")
        XCTAssertEqual(capture.sceneDisplayOrder, ["A1", "B2"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.backupURL(forDisplayUUID: "A1", originalURL: first).path))

        capture.capture(displayUUID: "A1", url: second.absoluteString)
        try store.save(capture)
        let backup = store.backupURL(forDisplayUUID: "A1", originalURL: second)
        XCTAssertEqual(try Data(contentsOf: backup), Data("second".utf8))
    }
}
