import CoreGraphics
import XCTest
@testable import WijetiCore

final class AerialCatalogTests: XCTestCase {
    func testParsesAssetsManifestWithCommunityFractions() throws {
        let json = """
        { "assets": [
          { "id": "florida", "timeOfDay": "sunset", "accessibilityLabel": "Florida", "title": "Miami",
            "scene": "city",
            "url-4K-SDR-240FPS": "github.com/example/miami.4k.mov",
            "url-1080-H264": "https://example.com/miami.1080.mov",
            "pointsOfInterest": { "0": "Sunset flight around downtown Miami" } }
        ] }
        """
        let videos = try AerialCatalog.parse(data: Data(json.utf8))
        XCTAssertEqual(videos.count, 1)
        let video = try XCTUnwrap(videos.first)
        XCTAssertEqual(video.id, "florida")
        XCTAssertEqual(video.title, "Miami")
        XCTAssertEqual(video.caption, "Sunset flight around downtown Miami")
        XCTAssertEqual(video.timeOfDay, .golden)
        XCTAssertEqual(video.scene, "city")
        XCTAssertEqual(video.source, .aerial)
        // 240 fps wins over 1080p H.264, and a scheme-less community URL gets https://.
        XCTAssertEqual(video.url.absoluteString, "https://github.com/example/miami.4k.mov")
    }

    func testParsesLegacyFlatArrayWithSrcKeys() throws {
        let json = """
        [ { "id": "A1", "accessibilityLabel": "Africa Night", "timeOfDay": "night", "type": "space",
            "src": { "H2641080p": "sylvan.apple.com/Videos/africa.mov" } } ]
        """
        let video = try XCTUnwrap(AerialCatalog.parse(data: Data(json.utf8)).first)
        XCTAssertEqual(video.title, "Africa Night")
        XCTAssertEqual(video.timeOfDay, .night)
        XCTAssertEqual(video.scene, "space")
        XCTAssertEqual(video.url.host, "sylvan.apple.com")
    }

    func testSkipsUnplayableEntriesAndDetectsHLS() throws {
        let json = """
        [ { "id": "bad" },
          { "id": "live", "title": "Live cam", "url": "https://example.com/live/stream.m3u8" } ]
        """
        let videos = try AerialCatalog.parse(data: Data(json.utf8))
        XCTAssertEqual(videos.count, 1)
        XCTAssertEqual(videos[0].source, .live)
        XCTAssertTrue(videos[0].isLive)
    }

    func testRejectsUnrecognisedManifest() {
        XCTAssertThrowsError(try AerialCatalog.parse(data: Data("{\"nope\":1}".utf8)))
    }

    func testLocalLibraryFindsSupportedFilesOnly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["b.mp4", "a.MOV", "notes.txt", ".hidden.mp4"] {
            FileManager.default.createFile(atPath: folder.appendingPathComponent(name).path, contents: Data())
        }
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("subfolder.mov"),
            withIntermediateDirectories: true
        )
        let videos = LocalVideoLibrary.videos(in: folder)
        XCTAssertEqual(videos.map(\.title), ["a", "b"])
        XCTAssertTrue(videos.allSatisfy { $0.source == .local })
    }

    func testNormalisedRejectsNonHttpSchemesAndAllowsHttpHttps() {
        XCTAssertNil(AerialCatalog.normalised("file:///etc/passwd"))
        XCTAssertNil(AerialCatalog.normalised("javascript:alert(1)"))
        XCTAssertNil(AerialCatalog.normalised("ftp://example.com/a.mov"))
        XCTAssertEqual(
            AerialCatalog.normalised("https://example.com/a.mov")?.absoluteString,
            "https://example.com/a.mov"
        )
        XCTAssertEqual(
            AerialCatalog.normalised("github.com/a/b.mov")?.absoluteString,
            "https://github.com/a/b.mov"
        )
    }
}

final class DisplayTopologyTests: XCTestCase {
    private let primary = DisplayGeometry(id: "1", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
    private let right = DisplayGeometry(id: "2", frame: CGRect(x: 1920, y: 0, width: 2560, height: 1440))
    private let above = DisplayGeometry(id: "3", frame: CGRect(x: 0, y: 1080, width: 1920, height: 1080))

    func testCanvasIsTheUnionOfEveryDisplay() {
        XCTAssertEqual(DisplayTopology.canvas(for: [primary, right, above]),
                       CGRect(x: 0, y: 0, width: 4480, height: 2160))
    }

    func testIndependentUsesTheDisplaysOwnFrame() {
        let slice = DisplayTopology.slice(for: right, among: [primary, right], arrangement: .independent)
        XCTAssertEqual(slice?.canvas, CGRect(origin: .zero, size: right.frame.size))
        XCTAssertEqual(slice?.slice, CGRect(origin: .zero, size: right.frame.size))
        XCTAssertEqual(slice?.isFlipped, false)
    }

    func testMirroredFlipsAlternateDisplays() {
        let displays = [primary, right, above]
        XCTAssertEqual(DisplayTopology.slice(for: primary, among: displays, arrangement: .mirrored)?.isFlipped, false)
        XCTAssertEqual(DisplayTopology.slice(for: right, among: displays, arrangement: .mirrored)?.isFlipped, true)
        XCTAssertEqual(DisplayTopology.slice(for: above, among: displays, arrangement: .mirrored)?.isFlipped, false)
    }

    func testSpannedMapsEachDisplayIntoOneCanvas() {
        let displays = [primary, right, above]
        let slice = DisplayTopology.slice(for: right, among: displays, arrangement: .spanned)
        XCTAssertEqual(slice?.canvas, CGRect(x: 0, y: 0, width: 4480, height: 2160))
        XCTAssertEqual(slice?.slice, CGRect(x: 1920, y: 0, width: 2560, height: 1440))

        let upper = DisplayTopology.slice(for: above, among: displays, arrangement: .spanned)
        XCTAssertEqual(upper?.slice, CGRect(x: 0, y: 1080, width: 1920, height: 1080))
    }

    func testSliceIsNilForAnEmptyLayout() {
        XCTAssertNil(DisplayTopology.slice(for: primary, among: [], arrangement: .spanned))
        XCTAssertNil(DisplayTopology.slice(for: primary, among: [right], arrangement: .independent))
    }
}

final class OcclusionCalculatorTests: XCTestCase {
    private let display = CGRect(x: 0, y: 0, width: 1000, height: 1000)

    func testHalfCoveredDisplayIsHalf() {
        let report = OcclusionCalculator.report(
            display: display,
            windows: [OccludingWindow(frame: CGRect(x: 0, y: 0, width: 1000, height: 500),
                                      bundleID: "com.example.app", ownerName: "App")]
        )
        XCTAssertEqual(report.coverage, 0.5, accuracy: 0.03)
        XCTAssertEqual(report.perApp["com.example.app"] ?? 0, 0.5, accuracy: 0.03)
    }

    func testIgnoredAppsDoNotCount() {
        let window = OccludingWindow(frame: display, bundleID: "com.example.hud", ownerName: "HUD")
        XCTAssertEqual(OcclusionCalculator.report(display: display, windows: [window],
                                                  ignored: ["com.example.hud"]).coverage, 0)
        XCTAssertEqual(OcclusionCalculator.report(display: display, windows: [window],
                                                  ignored: ["hud"]).coverage, 0)
    }

    func testOverlappingWindowsCountOnce() {
        let a = OccludingWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 600), bundleID: "a", ownerName: "A")
        let b = OccludingWindow(frame: CGRect(x: 200, y: 200, width: 600, height: 600), bundleID: "b", ownerName: "B")
        let report = OcclusionCalculator.report(display: display, windows: [a, b])
        XCTAssertEqual(report.coverage, 0.56, accuracy: 0.03)
        XCTAssertGreaterThan(report.perApp["a"] ?? 0, 0)
        XCTAssertGreaterThan(report.perApp["b"] ?? 0, 0)
    }

    func testWindowsOnOtherDisplaysAreIgnored() {
        let elsewhere = OccludingWindow(frame: CGRect(x: 5000, y: 0, width: 800, height: 800),
                                        bundleID: "x", ownerName: "X")
        XCTAssertEqual(OcclusionCalculator.report(display: display, windows: [elsewhere]).coverage, 0)
    }

    func testWorstCoveragePicksTheBusiestDisplay() {
        XCTAssertEqual(OcclusionCalculator.worstCoverage([
            OcclusionReport(coverage: 0.2, perApp: [:]),
            OcclusionReport(coverage: 0.9, perApp: [:]),
        ]), 0.9)
    }
}

final class PlaybackGuardTests: XCTestCase {
    func testDefaultsOnlyPauseUnderThermalPressure() {
        let hot = MachineConditions(thermalPressure: true)
        XCTAssertEqual(PlaybackGuard.reasons(guards: PlaybackGuards(), conditions: hot), [.thermalPressure])
        XCTAssertEqual(PlaybackGuard.reasons(guards: PlaybackGuards(), conditions: MachineConditions()), [])
    }

    func testCoverageThresholdIsInclusive() {
        let guards = PlaybackGuards(pauseWhenCovered: true, coverageThreshold: 0.6)
        XCTAssertEqual(PlaybackGuard.reasons(guards: guards, conditions: MachineConditions(coverage: 0.59)), [])
        XCTAssertEqual(PlaybackGuard.reasons(guards: guards, conditions: MachineConditions(coverage: 0.6)), [.hidden])
    }

    func testMachineGuardsAreOptIn() {
        var guards = PlaybackGuards()
        guards.pauseWhenCovered = false
        guards.pauseUnderThermalPressure = false
        let conditions = MachineConditions(onBattery: true, lowPowerMode: true, cameraInUse: true, coverage: 1)
        XCTAssertEqual(PlaybackGuard.reasons(guards: guards, conditions: conditions), [])
        guards.pauseOnBattery = true
        guards.pauseInLowPowerMode = true
        guards.pauseWhileCameraInUse = true
        XCTAssertEqual(PlaybackGuard.reasons(guards: guards, conditions: conditions),
                       [.battery, .lowPowerMode, .camera])
    }

    func testManualPauseBeatsEverythingAndOverrideResumes() {
        let guards = PlaybackGuards()
        let hot = MachineConditions(thermalPressure: true)
        XCTAssertFalse(PlaybackGuard.shouldPlay(guards: guards, conditions: hot,
                                                manuallyPaused: true, overrideActive: true))
        XCTAssertTrue(PlaybackGuard.shouldPlay(guards: guards, conditions: hot,
                                               manuallyPaused: false, overrideActive: true))
        XCTAssertFalse(PlaybackGuard.shouldPlay(guards: guards, conditions: hot,
                                                manuallyPaused: false, overrideActive: false))
    }
}

final class DesktopVideoSettingsTests: XCTestCase {
    func testOldOrPartialFileLoadsWithDefaults() throws {
        let json = #"{"isEnabled": true, "playbackRate": 0.5}"#
        let settings = try JSONDecoder().decode(DesktopVideoSettings.self, from: Data(json.utf8))
        XCTAssertTrue(settings.isEnabled)
        XCTAssertEqual(settings.playbackRate, 0.5)
        XCTAssertEqual(settings.arrangement, .independent)
        XCTAssertEqual(settings.guards, PlaybackGuards())
    }

    func testUnknownEnumValuesFallBackWithoutFailingDecode() throws {
        let json = #"{"isEnabled":true,"arrangement":"future","transition":"wipe","playbackSource":"mars"}"#
        let settings = try JSONDecoder().decode(DesktopVideoSettings.self, from: Data(json.utf8))
        XCTAssertTrue(settings.isEnabled)
        XCTAssertEqual(settings.arrangement, .independent)
        XCTAssertEqual(settings.transition, .crossfade)
        XCTAssertEqual(settings.playbackSource, .stream)
    }

    func testValuesAreClamped() {
        var settings = DesktopVideoSettings.default
        settings.playbackRate = 9
        settings.autoAdvanceInterval = 2
        settings.rotation = 45
        XCTAssertEqual(settings.clampedRate, 2.0)
        XCTAssertEqual(settings.clampedInterval, 15)
        XCTAssertEqual(settings.clampedRotation, 0)
        settings.rotation = -90
        XCTAssertEqual(settings.clampedRotation, 270)
    }

    func testRoundTripsThroughTheStore() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = DesktopVideoSettingsStore(url: url)
        var settings = DesktopVideoSettings.default
        settings.isEnabled = true
        settings.videosFolder = "/tmp/videos"
        settings.playlist = [WallpaperVideo(id: "a", title: "A",
                                            url: URL(string: "https://example.com/a.mov")!,
                                            source: .aerial)]
        try store.save(settings)
        XCTAssertEqual(store.load(), settings)
    }

    func testCachePolicySkipsEvictionWhenIncomingExceedsQuota() {
        let existing = VideoCacheEntry(
            url: "https://example.com/a.mov",
            fileName: "a.mov",
            bytes: 100,
            lastAccessed: Date(timeIntervalSince1970: 10)
        )
        XCTAssertEqual(
            VideoCachePolicy.evictions(entries: [existing], quota: 200, incoming: 250),
            []
        )
    }
}
