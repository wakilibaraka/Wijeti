import XCTest
@testable import WijetiCore
@testable import WijetiMacOS

@MainActor
final class PowerUserURLTests: XCTestCase {
    func testHandlerDispatchesEveryAction() {
        var calls: [String] = []
        let handler = URLActionHandler(
            openLibrary: { calls.append("library:\($0 ?? "-")") },
            addWidget: { calls.append("add:\($0)") },
            openWallpaperFolder: { calls.append("wallpaper:\($0 ?? "-")") },
            applyScene: { calls.append("scene:\($0)") },
            setCalmDesktop: { calls.append("calm:\($0)") },
            playback: { calls.append("playback:\($0.rawValue)") },
            refreshWidgets: { calls.append("refresh") },
            reloadWidgets: { calls.append("reload") },
            setWidgetsLocked: { calls.append("lock:\($0)") },
            setWidgetsInteractive: { calls.append("interactive:\($0)") },
            setLayoutEditing: { calls.append("layout:\($0)") }
        )
        let urls = [
            "wijeti://refresh",
            "wijeti://reload",
            "wijeti://lock/on",
            "wijeti://interactive/off",
            "wijeti://layout/on",
            "wijeti://playback/pause",
            "wijeti://playback/resume",
        ]
        for url in urls {
            XCTAssertTrue(handler.handle(URL(string: url)!), url)
        }
        XCTAssertEqual(calls, [
            "refresh", "reload", "lock:true", "interactive:false", "layout:true",
            "playback:pause", "playback:resume",
        ])
        XCTAssertFalse(handler.handle(URL(string: "wijeti://nonsense")!))
    }

    func testManualPausedCommandsAreIdempotent() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-power-url-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        AppDefaults.current.set(false, forKey: VideoWallpaperController.overrideKey)
        defer { AppDefaults.current.removeObject(forKey: VideoWallpaperController.overrideKey) }
        let store = DesktopVideoSettingsStore(
            url: scratch.appendingPathComponent("DesktopVideo.json")
        )
        let controller = VideoWallpaperController(store: store, paintsSurfaces: false)

        controller.setManualPaused(true)
        XCTAssertTrue(controller.isPaused)
        controller.setManualPaused(true)
        XCTAssertTrue(controller.isPaused)

        controller.overrideGuards()
        XCTAssertTrue(controller.isOverriding)
        controller.setManualPaused(true)
        XCTAssertTrue(controller.isPaused)
        controller.setManualPaused(false)
        XCTAssertFalse(controller.isPaused)
        XCTAssertFalse(controller.isOverriding)
        controller.setManualPaused(false)
        XCTAssertFalse(controller.isPaused)
    }
}
