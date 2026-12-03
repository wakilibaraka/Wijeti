import XCTest
@testable import WijetiCore

/// Depth's own display arrangement: the setting the Displays picker used to write into the video
/// settings, and the per-display scene rules that follow from it.
final class DepthArrangementTests: XCTestCase {
    private func decode(_ json: String) throws -> DepthWallpaperSettings {
        try JSONDecoder().decode(DepthWallpaperSettings.self, from: Data(json.utf8))
    }

    func testFilesWrittenBeforeArrangementAreIndependent() throws {
        let settings = try decode(#"{"isEnabled":true,"activePackID":"fuji-express-depth"}"#)
        XCTAssertEqual(settings.arrangement, .independent)
    }

    func testUnknownArrangementFallsBackRatherThanFailingTheFile() throws {
        let settings = try decode(#"{"arrangement":"mosaic","isEnabled":true}"#)
        XCTAssertEqual(settings.arrangement, .independent)
        XCTAssertTrue(settings.isEnabled)
    }

    func testArrangementRoundTrips() throws {
        let settings = DepthWallpaperSettings(
            isEnabled: true,
            activePackID: "window-horizon-depth",
            displaySceneAssignments: ["A": "fuji-express-depth"],
            arrangement: .spanned
        )
        let decoded = try JSONDecoder().decode(
            DepthWallpaperSettings.self,
            from: try JSONEncoder().encode(settings)
        )
        XCTAssertEqual(decoded, settings)
        XCTAssertEqual(decoded.arrangement, .spanned)
    }

    /// A per-display scene is only meaningful in Independent: the shared arrangements are one
    /// picture across the whole desktop.
    func testPerDisplayAssignmentIsHonouredOnlyWhenIndependent() {
        let settings = DepthWallpaperSettings(
            activePackID: "window-horizon-depth",
            displaySceneAssignments: ["A": "fuji-express-depth"]
        )
        XCTAssertEqual(settings.packID(forDisplayUUID: "A"), "fuji-express-depth")
        XCTAssertEqual(settings.packID(forDisplayUUID: "B"), "window-horizon-depth")
        XCTAssertEqual(settings.packID(forDisplayUUID: "A", arrangement: .cloned), "window-horizon-depth")
        XCTAssertEqual(settings.packID(forDisplayUUID: "A", arrangement: .spanned), "window-horizon-depth")
        XCTAssertEqual(settings.packID(forDisplayUUID: "A", arrangement: .mirrored), "window-horizon-depth")
        XCTAssertEqual(settings.packID(forDisplayUUID: "A", arrangement: .independent),
                       "fuji-express-depth")
    }

    func testSpannedSlicesTheDesktopAndMirroredFlipsTheSecondDisplay() {
        let left = DisplayGeometry(id: "L", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let right = DisplayGeometry(id: "R", frame: CGRect(x: 1920, y: 0, width: 1920, height: 1080))
        let displays = [left, right]

        let spanned = DisplayTopology.slice(for: right, among: displays, arrangement: .spanned)
        XCTAssertEqual(spanned?.canvas.width, 3840)
        XCTAssertEqual(spanned?.slice.minX, 1920)
        XCTAssertEqual(spanned?.isFlipped, false)

        let mirroredLeft = DisplayTopology.slice(for: left, among: displays, arrangement: .mirrored)
        let mirroredRight = DisplayTopology.slice(for: right, among: displays, arrangement: .mirrored)
        XCTAssertEqual(mirroredLeft?.isFlipped, false)
        XCTAssertEqual(mirroredRight?.isFlipped, true)

        // A single picture per display: the whole frame is the slice.
        XCTAssertEqual(spanned?.slice.width, 1920)
        XCTAssertEqual(mirroredLeft?.slice.width, 1920)
    }
}
