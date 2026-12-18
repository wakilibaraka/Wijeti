import CoreGraphics
import Foundation
import XCTest
@testable import WijetiCore

final class DepthWallpaperTests: XCTestCase {
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func localDate(hour: Int, minute: Int) -> Date {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 6
        comps.day = 21
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return Calendar.current.date(from: comps)!
    }

    func testCatalogWallpapersJsonDecodesBuiltInDepthPacks() throws {
        let url = repoRoot.appendingPathComponent("catalog/wallpapers.json")
        let data = try Data(contentsOf: url)
        let packs = try DepthWallpaperCatalogDocument.decodeDepthPacks(from: data)

        XCTAssertEqual(packs.map(\.id), [
            "fuji-express-depth",
            "window-horizon-depth",
            "eberlsee-6k-depth",
            "connemara-6k-depth"
        ])

        let fuji = try XCTUnwrap(packs.first { $0.id == "fuji-express-depth" })
        XCTAssertEqual(fuji.name, "Mount Fuji & Express Train")
        XCTAssertTrue(fuji.depthEnabled)
        XCTAssertEqual(fuji.clockStyle.fontFamily, .sfProRounded)
        XCTAssertEqual(fuji.clockStyle.fontSizeVw, 24, accuracy: 0.01)
        XCTAssertEqual(fuji.clockStyle.trackingEm, -0.04, accuracy: 0.001)
        XCTAssertEqual(fuji.clockStyle.offsetYPercent, -8, accuracy: 0.01)
        XCTAssertEqual(fuji.phases.map(\.phase), [.sunrise, .day, .sunset, .night])

        for pack in packs {
            for phase in pack.phases {
                let base = repoRoot.appendingPathComponent(phase.baseUrl)
                XCTAssertTrue(FileManager.default.fileExists(atPath: base.path), "missing \(phase.baseUrl)")
                if let maskRel = phase.foregroundMaskUrl {
                    let mask = repoRoot.appendingPathComponent(maskRel)
                    XCTAssertTrue(FileManager.default.fileExists(atPath: mask.path), "missing \(maskRel)")
                }
            }
        }
    }

    func testPhaseResolutionAcrossDayAndMidnightWrap() throws {
        let data = try Data(contentsOf: repoRoot.appendingPathComponent("catalog/wallpapers.json"))
        let fuji = try XCTUnwrap(DepthWallpaperCatalogDocument.decodeDepthPacks(from: data).first)

        XCTAssertEqual(fuji.resolvedPhase(at: localDate(hour: 0, minute: 30))?.phase, .night)
        XCTAssertEqual(fuji.resolvedPhase(at: localDate(hour: 5, minute: 29))?.phase, .night)
        XCTAssertEqual(fuji.resolvedPhase(at: localDate(hour: 6, minute: 0))?.phase, .sunrise)
        XCTAssertEqual(fuji.resolvedPhase(at: localDate(hour: 9, minute: 19))?.phase, .day)
        XCTAssertEqual(fuji.resolvedPhase(at: localDate(hour: 18, minute: 30))?.phase, .sunset)
        XCTAssertEqual(fuji.resolvedPhase(at: localDate(hour: 22, minute: 0))?.phase, .night)

        // Manual override and time scrubber take priority over clock time.
        XCTAssertEqual(
            fuji.resolvedPhase(at: localDate(hour: 9, minute: 19), overridePhase: .sunset)?.phase,
            .sunset
        )
        XCTAssertEqual(
            fuji.resolvedPhase(at: localDate(hour: 9, minute: 19), overrideMinutes: 23 * 60)?.phase,
            .night
        )
    }

    func testPhaseResolutionWithSolarCoordinates() throws {
        let data = try Data(contentsOf: repoRoot.appendingPathComponent("catalog/wallpapers.json"))
        let fuji = try XCTUnwrap(DepthWallpaperCatalogDocument.decodeDepthPacks(from: data).first)

        let formatter = ISO8601DateFormatter()
        let noonNairobi = formatter.date(from: "2026-06-21T09:00:00Z")!
        let nightNairobi = formatter.date(from: "2026-06-21T00:30:00Z")!

        XCTAssertEqual(
            fuji.resolvedPhase(at: noonNairobi, latitude: -1.29, longitude: 36.82)?.phase,
            .day
        )
        XCTAssertEqual(
            fuji.resolvedPhase(at: nightNairobi, latitude: -1.29, longitude: 36.82)?.phase,
            .night
        )
    }

    func testNextTransitionDateAdvancesToNextPhaseBoundary() throws {
        let data = try Data(contentsOf: repoRoot.appendingPathComponent("catalog/wallpapers.json"))
        let fuji = try XCTUnwrap(DepthWallpaperCatalogDocument.decodeDepthPacks(from: data).first)

        let morning = localDate(hour: 9, minute: 19)
        let next = try XCTUnwrap(fuji.nextTransitionDate(after: morning))
        XCTAssertGreaterThan(next, morning)
        XCTAssertEqual(fuji.resolvedPhase(at: next)?.phase, .sunset)

        let lateNight = localDate(hour: 23, minute: 0)
        let nextMorning = try XCTUnwrap(fuji.nextTransitionDate(after: lateNight))
        XCTAssertGreaterThan(nextMorning, lateNight)
        XCTAssertEqual(fuji.resolvedPhase(at: nextMorning)?.phase, .sunrise)
    }

    func testSettingsRoundTripAndPerDisplayAssignments() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-depth-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = DepthWallpaperSettingsStore(url: tempDir.appendingPathComponent("DepthWallpaper.json"))
        var settings = DepthWallpaperSettings()
        settings.isEnabled = true
        settings.activePackID = "fuji-express-depth"
        settings.displaySceneAssignments = ["DISPLAY-2": "window-horizon-depth"]
        settings.clockStyle.fontFamily = .newYorkSerif
        settings.clockStyle.fontSizeVw = 28
        settings.clockStyle.depthOcclusionStrength = 0.85
        settings.companions.musicDockTheme = .vinylTurntable
        settings.companions.musicDockIdleBehavior = .keepLastTrack
        settings.companions.musicDockLocked = true
        settings.companions.musicDockCustomPosition = CGPoint(x: 0.72, y: 0.81)
        settings.companions.displayPolicy = .allDisplays

        try store.save(settings)
        let loaded = store.load()
        XCTAssertEqual(loaded, settings)
        XCTAssertEqual(loaded.packID(forDisplayUUID: "DISPLAY-1"), "fuji-express-depth")
        XCTAssertEqual(loaded.packID(forDisplayUUID: "DISPLAY-2"), "window-horizon-depth")

        // Resilient decoding of partial JSON (simulating older settings files)
        try "{}".data(using: .utf8)!.write(to: store.fileURL)
        let fallback = store.load()
        XCTAssertFalse(fallback.isEnabled)
        XCTAssertEqual(fallback.activePackID, "fuji-express-depth")
        XCTAssertFalse(fallback.companions.musicDockPinnedToReference)
        XCTAssertFalse(fallback.companions.musicDockLocked)
        XCTAssertFalse(fallback.companions.showMusicDock)
        XCTAssertTrue(fallback.companions.showTopCenterPill)
        XCTAssertTrue(fallback.companions.showBatteryWidget)
        XCTAssertTrue(fallback.companions.showCalendarWidget)
    }

    func testCustomPackStoreCopiesPhotosAndMasks() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-custom-pack-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let srcBase = tempDir.appendingPathComponent("photo.jpg")
        let srcMask = tempDir.appendingPathComponent("mask.png")
        try Data("fake-jpg".utf8).write(to: srcBase)
        try Data("fake-png".utf8).write(to: srcMask)

        let store = DepthCustomPackStore.standard(settingsDirectory: tempDir)
        let pack = try store.saveCustomPack(
            id: "custom-alpine",
            name: "Alpine Sunrise",
            phases: [(phase: .day, baseSource: srcBase, maskSource: srcMask)]
        )

        XCTAssertTrue(pack.isCustom)
        XCTAssertEqual(pack.phases.count, 1)
        let savedBase = try XCTUnwrap(pack.phases.first?.baseUrl)
        let savedMask = try XCTUnwrap(pack.phases.first?.foregroundMaskUrl)
        XCTAssertTrue(FileManager.default.fileExists(atPath: savedBase))
        XCTAssertTrue(FileManager.default.fileExists(atPath: savedMask))
        XCTAssertNotEqual(savedBase, srcBase.path)

        store.deletePack(id: "custom-alpine")
        XCTAssertFalse(FileManager.default.fileExists(atPath: savedBase))
    }

    func testCustomPackStoreRejectsTraversalIDs() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-depth-traversal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sibling = tempDir.appendingPathComponent("Important.json")
        try Data("keep".utf8).write(to: sibling)
        let srcBase = tempDir.appendingPathComponent("photo.jpg")
        try Data("jpg".utf8).write(to: srcBase)

        let store = DepthCustomPackStore.standard(settingsDirectory: tempDir)
        store.deletePack(id: "..")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sibling.path))

        XCTAssertThrowsError(
            try store.saveCustomPack(
                id: "../escape",
                name: "Bad",
                phases: [(phase: .day, baseSource: srcBase, maskSource: nil)]
            )
        ) { error in
            XCTAssertEqual(error as? DepthCustomPackStore.StoreError, .invalidPackID("../escape"))
        }
    }
}
