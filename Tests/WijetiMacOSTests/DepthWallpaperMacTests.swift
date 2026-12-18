import AppKit
import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import WijetiCore
@testable import WijetiMacOS

final class DepthWallpaperMacTests: XCTestCase {
    func testNowPlayingPayloadDecodesArtworkDataAndElapsedTimeNow() throws {
        let pngStub = Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString()
        let json = """
        {
          "title": "Dirty Deeds Done Dirt Cheap",
          "artist": "AC/DC",
          "duration": 232.0,
          "elapsedTime": 60.0,
          "elapsedTimeNow": 66.0,
          "playing": true,
          "artworkData": "\(pngStub)"
        }
        """
        let payload = try JSONDecoder().decode(NowPlayingPayload.self, from: Data(json.utf8))
        let track = try XCTUnwrap(payload.richTrack)
        XCTAssertEqual(track.snapshot.title, "Dirty Deeds Done Dirt Cheap")
        XCTAssertEqual(track.snapshot.artist, "AC/DC")
        XCTAssertEqual(track.snapshot.elapsed ?? 0, 66.0, accuracy: 0.01)
        XCTAssertEqual(track.artworkData, Data([0x89, 0x50, 0x4E, 0x47]))
    }

    func testImageSegmenterGeneratesMatchingSizeMaskWithTransparentSkyAndOpaqueMountain() throws {
        let width = 320
        let height = 180
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return XCTFail("Failed to allocate CGContext")
        }

        // Upper half: bright cerulean sky; Lower half: dark slate mountain.
        // Note CGContext origin is bottom-left.
        ctx.setFillColor(red: 0.25, green: 0.58, blue: 0.88, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        ctx.setFillColor(red: 0.08, green: 0.12, blue: 0.15, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))

        let synthetic = try XCTUnwrap(ctx.makeImage())
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-seg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let outURL = tempDir.appendingPathComponent("mask.png")
        _ = try ImageSegmenter.generateMask(from: synthetic, to: outURL)

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(outURL as CFURL, nil))
        let maskCG = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(maskCG.width, width)
        XCTAssertEqual(maskCG.height, height)

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let readCtx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return XCTFail("Failed to allocate readback CGContext")
        }
        readCtx.draw(maskCG, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Top-center sky pixel (y = 10 in top-down buffer) should be transparent.
        let skyAlpha = pixels[(10 * width + width / 2) * 4 + 3]
        // Bottom-center mountain pixel (y = height - 15) should be opaque.
        let mountainAlpha = pixels[((height - 15) * width + width / 2) * 4 + 3]

        XCTAssertLessThan(skyAlpha, 20)
        XCTAssertGreaterThan(mountainAlpha, 235)
    }

    @MainActor
    func testPreviewResolvesSavedSceneModuleFrames() throws {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw XCTSkip("No display is available for the preview mapping test")
        }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-depth-preview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let json = #"{"isEnabled":true,"activePackID":"eberlsee-6k-depth","phaseOverride":"day","companions":{}}"#
        try Data(json.utf8).write(to: dir.appendingPathComponent("DepthWallpaper.json"))

        let controller = DepthWallpaperController(
            bridge: BridgeHost(paths: BridgePaths(directory: dir)),
            settingsDirectory: dir,
            paintsSurfaces: false
        )
        let uuid = WallpaperEngine.displayUUID(for: screen) ?? "test-display"
        let area = screen.visibleFrame.insetBy(dx: 10, dy: 10)
        controller.workAreaProvider = { _ in area }
        let savedClock = CGRect(x: 240, y: 150, width: 520, height: 230)
        let savedCalendar = CGRect(x: 320, y: 400, width: 168, height: 166)
        controller.moduleGeometryProvider = { id, display in
            guard display == uuid else { return nil }
            if id == DepthModuleKind.clock.moduleID { return WidgetGeometry(frame: savedClock) }
            if id == DepthModuleKind.calendar.moduleID { return WidgetGeometry(frame: savedCalendar) }
            return nil
        }

        let frames = try XCTUnwrap(controller.displayModuleFrames(forDisplayUUID: uuid))
        let clock = try XCTUnwrap(frames[.clock])
        XCTAssertEqual(clock.minX, savedClock.minX + (area.minX - screen.frame.minX), accuracy: 0.1)
        XCTAssertEqual(clock.minY, savedClock.minY + (screen.frame.maxY - area.maxY), accuracy: 0.1)
        XCTAssertEqual(clock.width, savedClock.width, accuracy: 0.1)
        XCTAssertEqual(clock.height, savedClock.height, accuracy: 0.1)
        let calendar = try XCTUnwrap(frames[.calendar])
        XCTAssertEqual(calendar.width, savedCalendar.width, accuracy: 0.1)
        XCTAssertEqual(calendar.height, savedCalendar.height, accuracy: 0.1)
        let date = try XCTUnwrap(frames[.date])
        XCTAssertFalse(date.insetBy(dx: 0.5, dy: 0.5).intersects(clock.insetBy(dx: 0.5, dy: 0.5)),
                       "unsaved modules keep avoiding the saved clock in the preview")
    }

    @MainActor
    func testMusicDockDirectDragResizeAndLock() throws {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw XCTSkip("No display is available for the music dock test")
        }
        let area = screen.visibleFrame.insetBy(dx: 20, dy: 20)
        let dock = MusicDockWindow(screen: screen, displayID: "test-display")
        defer { dock.teardown() }
        let settings = DepthCompanionSettings(showMusicDock: true, previewMusicDockWhenIdle: true)
        let target = CGRect(x: area.midX - 220, y: area.minY + 40, width: 440, height: 118)
        dock.update(settings: settings, liveTrack: nil, targetFrame: target, isLocked: false, area: area)
        XCTAssertTrue(dock.isVisible)

        let start = dock.frameForTesting
        let dragLine = dock.smokeDrag(by: CGSize(width: 100, height: -30))
        XCTAssertTrue(dragLine.contains("drag"))
        let afterDrag = dock.frameForTesting
        XCTAssertGreaterThan(afterDrag.minX, start.minX)
        XCTAssertGreaterThan(afterDrag.minY, start.minY)

        let afterDragSize = afterDrag.size
        _ = dock.smokeResize(by: CGSize(width: 80, height: 30))
        let afterResize = dock.frameForTesting
        XCTAssertGreaterThan(afterResize.width, afterDragSize.width)
        XCTAssertGreaterThan(afterResize.height, afterDragSize.height)

        let lockedSettings = DepthCompanionSettings(showMusicDock: true, previewMusicDockWhenIdle: true)
        dock.update(settings: lockedSettings, liveTrack: nil, targetFrame: afterResize, isLocked: true, area: area)
        let locked = dock.frameForTesting
        _ = dock.smokeDrag(by: CGSize(width: -80, height: 20))
        XCTAssertEqual(dock.frameForTesting.origin.x, locked.origin.x, accuracy: 0.1)
        XCTAssertEqual(dock.frameForTesting.origin.y, locked.origin.y, accuracy: 0.1)
        _ = dock.smokeResize(by: CGSize(width: 60, height: 30))
        XCTAssertEqual(dock.frameForTesting.size.width, locked.width, accuracy: 0.1)
        XCTAssertEqual(dock.frameForTesting.size.height, locked.height, accuracy: 0.1)
    }

    @MainActor
    func testMusicDockResizeClampsToWorkAreaAndMinimums() throws {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw XCTSkip("No display is available for the music dock test")
        }
        let area = screen.visibleFrame.insetBy(dx: 20, dy: 20)
        let dock = MusicDockWindow(screen: screen, displayID: "test-display")
        defer { dock.teardown() }
        let settings = DepthCompanionSettings(showMusicDock: true, previewMusicDockWhenIdle: true)
        XCTAssertEqual(MusicDockWindow.minimumSize, DepthModuleLayout.minimumSize(for: .music))

        let nearRightEdge = CGRect(x: area.maxX - 440, y: area.minY + 200, width: 440, height: 118)
        dock.update(settings: settings, liveTrack: nil, targetFrame: nearRightEdge, isLocked: false, area: area)
        _ = dock.smokeResize(by: CGSize(width: 500, height: 5000))
        let grown = dock.frameForTesting
        XCTAssertLessThanOrEqual(grown.maxX, area.maxX + 0.1, "resize must stay inside the work area on the right")
        XCTAssertGreaterThanOrEqual(grown.minY, area.minY - 0.1, "resize must stay inside the work area at the bottom")
        XCTAssertEqual(grown.maxY, nearRightEdge.maxY, accuracy: 0.1, "top edge stays fixed while resizing")

        let nearBottom = CGRect(x: area.minX + 200, y: area.minY + 4, width: 440, height: 118)
        dock.update(settings: settings, liveTrack: nil, targetFrame: nearBottom, isLocked: false, area: area)
        _ = dock.smokeResize(by: CGSize(width: -2000, height: -2000))
        let shrunk = dock.frameForTesting
        XCTAssertEqual(shrunk.size, MusicDockWindow.minimumSize)
        XCTAssertGreaterThanOrEqual(shrunk.minY, area.minY - 0.1)
    }

    @MainActor
    func testEditorItemsFilterDisabledModulesAndKeepLegacyMusicFrame() throws {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw XCTSkip("No display is available for the editor item test")
        }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-depth-editor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let json = """
        {
          "isEnabled": true,
          "activePackID": "eberlsee-6k-depth",
          "phaseOverride": "day",
          "companions": {
            "showCalendarWidget": false,
            "showMusicDock": true,
            "musicDockCustomPosition": {"x": 0.72, "y": 0.81}
          }
        }
        """
        try Data(json.utf8).write(to: dir.appendingPathComponent("DepthWallpaper.json"))
        let controller = DepthWallpaperController(
            bridge: BridgeHost(paths: BridgePaths(directory: dir)),
            settingsDirectory: dir,
            paintsSurfaces: false
        )
        let uuid = WallpaperEngine.displayUUID(for: screen) ?? "test-display"
        let area = screen.visibleFrame.insetBy(dx: 10, dy: 10)
        controller.workAreaProvider = { _ in area }

        let items = controller.editorItems(forDisplayUUID: uuid, area: area)
        XCTAssertEqual(items.count, 5, "disabled Calendar module is not listed in the editor")
        let music = try XCTUnwrap(items.first { $0.id == DepthModuleKind.music.moduleID })
        let resolved = controller.moduleFrames(
            in: area,
            displayUUID: uuid,
            style: controller.settings.clockStyle,
            theme: controller.settings.companions.musicDockTheme
        )
        XCTAssertEqual(music.frame, resolved[.music], "editor shows the migrated legacy Music position")
        XCTAssertNotEqual(music.frame, music.defaultFrame)

        controller.resetModuleLayout()
        XCTAssertNil(controller.settings.companions.musicDockCustomPosition)
        let resetMusic = try XCTUnwrap(
            controller.editorItems(forDisplayUUID: uuid, area: area)
                .first { $0.id == DepthModuleKind.music.moduleID }
        )
        XCTAssertEqual(resetMusic.frame, resetMusic.defaultFrame, "reset returns Music to the default slot")
        controller.stop()
    }

    @MainActor
    func testMusicLockToggleNotifiesLayoutMirror() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-depth-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let controller = DepthWallpaperController(
            bridge: BridgeHost(paths: BridgePaths(directory: dir)),
            settingsDirectory: dir,
            paintsSurfaces: false
        )
        var mirrored: [Bool] = []
        controller.onMusicLockChanged = { mirrored.append($0) }
        controller.update { $0.companions.musicDockLocked = true }
        XCTAssertEqual(mirrored, [true])
        controller.update { $0.companions.musicDockTheme = .vinylTurntable }
        XCTAssertEqual(mirrored, [true], "unrelated changes do not touch saved lock state")
        controller.stop()
    }

    @MainActor
    func testForegroundCutoutStaysAboveClockAfterClockResize() throws {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw XCTSkip("No display is available for the wallpaper surface test")
        }
        let surface = DepthWallpaperSurface(screen: screen, displayID: "test-display")
        let style = DepthClockStyle()
        let resizedClock = DepthModuleLayout.clockFrame(
            canvas: NativeWidgetSize(width: 2560, height: 1440),
            style: style
        ).insetBy(dx: -120, dy: -40)
        surface.present(
            baseURL: URL(fileURLWithPath: "/tmp/wijeti-test-base.jpg"),
            maskURL: URL(fileURLWithPath: "/tmp/wijeti-test-mask.png"),
            clockTint: "#FFFFFF",
            style: style,
            scrubberMinutes: nil,
            animated: false,
            clockFrame: resizedClock,
            showClock: true
        )
        XCTAssertTrue(surface.foregroundMaskIsAboveClock, "foreground cutout must render over the clock")
        XCTAssertEqual(surface.displayedClockFrame, resizedClock)
    }
}
