import Foundation
import XCTest
@testable import WijetiCore
@testable import WijetiMacOS

/// Drives the real `HostApp.applyScenePreset` path against the real video/depth controllers and
/// their on-disk settings, with only desktop painting disabled. This is the runtime proof that a
/// video scene switches engines, applies playback, and that a following depth scene restores the
/// user's own playlist.
@MainActor
final class SceneBackgroundApplyTests: XCTestCase {
    private let manualVideo = WallpaperVideo(
        id: "manual:one",
        title: "Manual One",
        url: URL(string: "https://example.com/manual.mov")!,
        source: .local
    )

    private func makeHost(playlist: [WallpaperVideo]) throws -> (HostApp, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-scene-\(UUID().uuidString)", isDirectory: true)
        let settings = root.appendingPathComponent("settings", isDirectory: true)
        let widgets = root.appendingPathComponent("widgets", isDirectory: true)
        let server = root.appendingPathComponent("server", isDirectory: true)
        for directory in [settings, widgets, server] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let store = DesktopVideoSettingsStore(
            url: settings.appendingPathComponent("DesktopVideo.json")
        )
        var seed = DesktopVideoSettings.default
        seed.playlist = playlist
        try store.save(seed)

        let platform = AppKitPlatform(
            serverResources: server,
            presetsDirectory: root.appendingPathComponent("presets", isDirectory: true)
        )
        let host = HostApp(
            platform: platform,
            widgetDirectory: widgets,
            settingsDirectory: settings,
            port: nil,
            loginShell: false,
            pollInterval: 60,
            buildsDesktopSurfaces: false
        )
        return (host, root)
    }

    private func videoScene(
        id: String,
        videoID: String,
        url: String,
        rate: Double,
        rotation: Int
    ) -> WholeMacScenePreset {
        WholeMacScenePreset(
            id: id,
            name: id,
            packId: "fuji-express-depth",
            backgroundEngine: .video,
            video: SceneVideoBackground(
                videoID: videoID,
                url: URL(string: url)!,
                title: videoID,
                pack: "community",
                timeOfDay: .day,
                source: .aerial,
                playbackRate: rate,
                rotation: rotation
            )
        )
    }

    private func depthScene() -> WholeMacScenePreset {
        WholeMacScenePreset(
            id: "depth-scene",
            name: "Depth Scene",
            packId: "window-horizon-depth",
            phaseMode: "sunset",
            minutes: 1085
        )
    }

    func testVideoSceneSwitchesEngineAppliesPlaybackAndDepthRestoresPlaylist() throws {
        let (host, root) = try makeHost(playlist: [manualVideo])
        defer { try? FileManager.default.removeItem(at: root) }

        // Start on Depth so the following switch is a real change of engine.
        host.applyScenePreset(depthScene())
        XCTAssertTrue(host.depthWallpaper.settings.isEnabled)
        XCTAssertFalse(host.videoWallpaper.settings.isEnabled)
        XCTAssertEqual(host.videoWallpaper.settings.playlist.map(\.id), ["manual:one"])

        host.applyScenePreset(
            videoScene(id: "video-a", videoID: "aerial:a", url: "https://example.com/a.mov",
                       rate: 0.5, rotation: 90)
        )
        XCTAssertTrue(host.videoWallpaper.settings.isEnabled, "video engine should own the background")
        XCTAssertFalse(host.depthWallpaper.settings.isEnabled, "depth engine should step aside")
        XCTAssertEqual(host.videoWallpaper.settings.playlist.map(\.id), ["aerial:a"])
        XCTAssertEqual(
            host.videoWallpaper.settings.playlist.first?.url,
            URL(string: "https://example.com/a.mov")
        )
        XCTAssertEqual(host.videoWallpaper.settings.clampedRate, 0.5)
        XCTAssertEqual(host.videoWallpaper.settings.clampedRotation, 90)

        // A depth scene takes the background back: the scene's playlist is replaced by the
        // user's own, which was captured when the first video scene applied.
        host.applyScenePreset(depthScene())
        XCTAssertFalse(host.videoWallpaper.settings.isEnabled)
        XCTAssertTrue(host.depthWallpaper.settings.isEnabled)
        XCTAssertEqual(host.videoWallpaper.settings.playlist.map(\.id), ["manual:one"])
        XCTAssertEqual(host.depthWallpaper.settings.activePackID, "window-horizon-depth")
    }

    func testMissingPlaylistEntryFallsBackToTheSceneSnapshot() throws {
        let (host, root) = try makeHost(playlist: [manualVideo])
        defer { try? FileManager.default.removeItem(at: root) }

        host.applyScenePreset(
            videoScene(id: "video-gone", videoID: "aerial:gone",
                       url: "https://example.com/gone.mov", rate: 1.0, rotation: 0)
        )
        XCTAssertTrue(host.videoWallpaper.settings.isEnabled)
        XCTAssertEqual(host.videoWallpaper.settings.playlist.map(\.id), ["aerial:gone"])
        XCTAssertEqual(
            host.videoWallpaper.settings.playlist.first?.url,
            URL(string: "https://example.com/gone.mov"),
            "a scene whose id is not in the playlist must use its saved snapshot"
        )
    }

    func testExistingPlaylistEntryWithTheSceneIDWins() throws {
        let cached = WallpaperVideo(
            id: "aerial:cached",
            title: "Cached",
            url: URL(string: "https://localhost/cached.mov")!,
            source: .aerial
        )
        let (host, root) = try makeHost(playlist: [manualVideo, cached])
        defer { try? FileManager.default.removeItem(at: root) }

        host.applyScenePreset(
            videoScene(id: "video-cached", videoID: "aerial:cached",
                       url: "https://example.com/remote.mov", rate: 1.0, rotation: 0)
        )
        XCTAssertEqual(host.videoWallpaper.settings.playlist.map(\.id), ["aerial:cached"])
        XCTAssertEqual(
            host.videoWallpaper.settings.playlist.first?.url,
            URL(string: "https://localhost/cached.mov"),
            "an existing playlist entry (e.g. a cached copy) should be preferred"
        )
    }
}
