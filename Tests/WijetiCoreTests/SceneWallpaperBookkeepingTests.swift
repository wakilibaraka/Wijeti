import XCTest
@testable import WijetiCore

/// The decisions `SceneWallpaperSync` makes: which displays get captured, painted and restored.
final class SceneWallpaperBookkeepingTests: XCTestCase {
    private let displayA = "A1"
    private let displayB = "B2"
    private let sceneDay = URL(fileURLWithPath: "/tmp/scene-day.png")
    private let sceneNight = URL(fileURLWithPath: "/tmp/scene-night.png")

    // MARK: - Capture first wins

    func testFirstPaintAsksForCaptureAndSecondPaintDoesNot() {
        var book = SceneWallpaperBookkeeping()

        let first = book.plan(
            sceneURLs: [displayA: sceneDay],
            liveDisplays: [displayA],
            enabled: true
        )
        XCTAssertEqual(first.capture, [displayA])
        XCTAssertEqual(first.paint, [displayA: sceneDay])
        XCTAssertTrue(first.restore.isEmpty)
        XCTAssertEqual(book.activeURL(forDisplayUUID: displayA), sceneDay)

        // Same scene: nothing to do at all, so the user's picture is never captured again.
        let second = book.plan(
            sceneURLs: [displayA: sceneDay],
            liveDisplays: [displayA],
            enabled: true
        )
        XCTAssertTrue(second.capture.isEmpty)
        XCTAssertTrue(second.paint.isEmpty)
        XCTAssertTrue(second.restore.isEmpty)

        // A different scene repaints, but keeps the original already captured.
        let third = book.plan(
            sceneURLs: [displayA: sceneNight],
            liveDisplays: [displayA],
            enabled: true
        )
        XCTAssertTrue(third.capture.isEmpty)
        XCTAssertEqual(third.paint, [displayA: sceneNight])
        XCTAssertEqual(book.activeURL(forDisplayUUID: displayA), sceneNight)
    }

    // MARK: - Restore on off

    func testTurningTheSyncOffRestoresEveryPaintedDisplay() {
        var book = SceneWallpaperBookkeeping()
        _ = book.plan(
            sceneURLs: [displayA: sceneDay, displayB: sceneDay],
            liveDisplays: [displayA, displayB],
            enabled: true
        )

        let off = book.plan(sceneURLs: [:], liveDisplays: [displayA, displayB], enabled: false)
        XCTAssertEqual(off.restore, [displayA, displayB])
        XCTAssertTrue(off.paint.isEmpty)
        XCTAssertTrue(off.capture.isEmpty)
        XCTAssertFalse(book.isActive)

        // Restoring again is a no-op.
        let again = book.plan(sceneURLs: [:], liveDisplays: [displayA, displayB], enabled: false)
        XCTAssertTrue(again.restore.isEmpty)

        // Turning it back on asks for a fresh paint and capture.
        let on = book.plan(
            sceneURLs: [displayA: sceneDay],
            liveDisplays: [displayA, displayB],
            enabled: true
        )
        XCTAssertEqual(on.capture, [displayA])
        XCTAssertEqual(on.paint, [displayA: sceneDay])
    }

    // MARK: - Still-picture takeover

    func testStillPictureTakeoverRestoresAndForgetsEverything() {
        var book = SceneWallpaperBookkeeping()
        _ = book.plan(
            sceneURLs: [displayA: sceneDay, displayB: sceneDay],
            liveDisplays: [displayA, displayB],
            enabled: true
        )

        // The still-picture engine owns the desktop: the sync is off for this pass. Every painted
        // display is scheduled for restore and the bookkeeping no longer claims anything.
        let takeover = book.plan(sceneURLs: [:], liveDisplays: [displayA, displayB], enabled: false)
        XCTAssertEqual(takeover.restore, [displayA, displayB])
        XCTAssertTrue(takeover.paint.isEmpty)
        XCTAssertFalse(book.isActive)
        XCTAssertNil(book.activeURL(forDisplayUUID: displayA))
        XCTAssertNil(book.activeURL(forDisplayUUID: displayB))

        // Even if a scene is still active, a pass without enabling paints nothing.
        let stillOwned = book.plan(sceneURLs: [:], liveDisplays: [displayA, displayB], enabled: false)
        XCTAssertTrue(stillOwned.paint.isEmpty)
        XCTAssertTrue(stillOwned.restore.isEmpty)
    }

    // MARK: - Display removal

    func testVanishedDisplayIsDroppedFromBookkeeping() {
        var book = SceneWallpaperBookkeeping()
        _ = book.plan(
            sceneURLs: [displayA: sceneDay, displayB: sceneDay],
            liveDisplays: [displayA, displayB],
            enabled: true
        )

        // B2 unplugged. Its entry must not linger, and the remaining display keeps its scene.
        let removed = book.plan(
            sceneURLs: [displayA: sceneDay, displayB: sceneDay],
            liveDisplays: [displayA],
            enabled: true
        )
        XCTAssertTrue(removed.restore.isEmpty)
        XCTAssertTrue(removed.paint.isEmpty)
        XCTAssertEqual(book.paintedDisplayUUIDs, [displayA])

        // Replugged later: the display is treated as fresh, so a paint needs a new capture.
        let replugged = book.plan(
            sceneURLs: [displayA: sceneDay, displayB: sceneDay],
            liveDisplays: [displayA, displayB],
            enabled: true
        )
        XCTAssertEqual(replugged.capture, [displayB])
        XCTAssertEqual(replugged.paint, [displayB: sceneDay])
    }

    func testVanishedDisplaySkippedDuringRestore() {
        var book = SceneWallpaperBookkeeping()
        _ = book.plan(
            sceneURLs: [displayA: sceneDay, displayB: sceneDay],
            liveDisplays: [displayA, displayB],
            enabled: true
        )

        // B2 went away before the sync turned off: restore applies to the live display only.
        let off = book.plan(sceneURLs: [:], liveDisplays: [displayA], enabled: false)
        XCTAssertEqual(off.restore, [displayA])
        XCTAssertFalse(book.isActive)
    }

    // MARK: - Scene removed or never assigned

    func testRemovingASceneFromALiveDisplayRestoresOnlyThatDisplay() {
        var book = SceneWallpaperBookkeeping()
        _ = book.plan(
            sceneURLs: [displayA: sceneDay, displayB: sceneDay],
            liveDisplays: [displayA, displayB],
            enabled: true
        )

        let partial = book.plan(
            sceneURLs: [displayA: sceneDay],
            liveDisplays: [displayA, displayB],
            enabled: true
        )
        XCTAssertEqual(partial.restore, [displayB])
        XCTAssertTrue(partial.paint.isEmpty)
        XCTAssertEqual(book.paintedDisplayUUIDs, [displayA])
    }

    func testNonLiveSceneIsNeverPainted() {
        var book = SceneWallpaperBookkeeping()
        let plan = book.plan(
            sceneURLs: [displayB: sceneDay],
            liveDisplays: [displayA],
            enabled: true
        )
        XCTAssertTrue(plan.paint.isEmpty)
        XCTAssertTrue(plan.capture.isEmpty)
        XCTAssertFalse(book.isActive)
    }
}
