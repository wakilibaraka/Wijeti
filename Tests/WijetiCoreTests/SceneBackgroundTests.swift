import Foundation
import XCTest
@testable import WijetiCore

/// The combined scene model: a preset can name a Depth pack or an Aerial video, and every scene
/// written before the video facet existed must still decode as a Depth scene.
final class SceneBackgroundTests: XCTestCase {
    private func sampleVideo() -> SceneVideoBackground {
        SceneVideoBackground(
            videoID: "aerial:coast",
            url: URL(string: "https://example.com/coast.mov")!,
            title: "Coast",
            pack: "community",
            timeOfDay: .day,
            source: .aerial,
            playbackRate: 0.5,
            rotation: 90
        )
    }

    func testLegacyJSONDecodesAsDepth() throws {
        let json = """
        {"id":"old","name":"Old","packId":"fuji-express-depth","phaseMode":"day","minutes":559}
        """.data(using: .utf8)!
        let preset = try JSONDecoder().decode(WholeMacScenePreset.self, from: json)
        XCTAssertEqual(preset.backgroundEngine, .depth)
        XCTAssertNil(preset.video)
        XCTAssertEqual(preset.schemaVersion, 1)
        XCTAssertEqual(preset.packId, "fuji-express-depth")
    }

    func testVideoBlockWithoutEngineInfersVideo() throws {
        let json = """
        {"id":"v","name":"V","packId":"fuji-express-depth","video":{
          "videoID":"aerial:coast","url":"https://example.com/coast.mov","title":"Coast","source":"aerial"
        }}
        """.data(using: .utf8)!
        let preset = try JSONDecoder().decode(WholeMacScenePreset.self, from: json)
        XCTAssertEqual(preset.backgroundEngine, .video)
        XCTAssertEqual(preset.video?.videoID, "aerial:coast")
    }

    func testVideoEngineWithoutVideoFallsBackToDepth() throws {
        let json = """
        {"id":"v","name":"V","packId":"fuji-express-depth","backgroundEngine":"video"}
        """.data(using: .utf8)!
        let preset = try JSONDecoder().decode(WholeMacScenePreset.self, from: json)
        XCTAssertEqual(preset.backgroundEngine, .depth)
        XCTAssertNil(preset.video)
    }

    func testCanonicalJSONRoundTripsVideoFacet() throws {
        let preset = WholeMacScenePreset(
            id: "v", name: "V", packId: "fuji-express-depth",
            backgroundEngine: .video, video: sampleVideo()
        )
        let data = try JSONEncoder().encode(preset)
        let decoded = try JSONDecoder().decode(WholeMacScenePreset.self, from: data)
        XCTAssertEqual(decoded.backgroundEngine, .video)
        XCTAssertEqual(decoded.video, sampleVideo())
    }

    func testWebExportAndImportRoundTripVideoFacet() throws {
        let preset = WholeMacScenePreset(
            id: "v", name: "V", packId: "fuji-express-depth",
            backgroundEngine: .video, video: sampleVideo()
        )
        let exported = try preset.exportWebCompatibleJSON()
        let reimported = try WholeMacScenePreset.decodeFlexible(from: exported)
        XCTAssertEqual(reimported.backgroundEngine, .video)
        XCTAssertEqual(reimported.video, sampleVideo())
    }

    func testDepthInitDropsAStrayVideoFacet() {
        let preset = WholeMacScenePreset(
            id: "d", name: "D", packId: "fuji-express-depth",
            backgroundEngine: .depth, video: sampleVideo()
        )
        XCTAssertEqual(preset.backgroundEngine, .depth)
        XCTAssertNil(preset.video)
    }
}
