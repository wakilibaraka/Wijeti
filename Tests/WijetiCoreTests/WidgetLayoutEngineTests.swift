import CoreGraphics
import XCTest
@testable import WijetiCore

final class WidgetSnapEngineTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let engine = WidgetSnapEngine()

    func testSnapsToScreenEdge() {
        let result = engine.snap(CGRect(x: 5, y: 300, width: 200, height: 100), in: bounds)
        XCTAssertEqual(result.frame.minX, 0, accuracy: 0.001)
        XCTAssertTrue(result.guides.contains { $0.orientation == .vertical && $0.position == 0 })
    }

    func testSnapsToSixteenPointMargin() {
        let result = engine.snap(CGRect(x: 19, y: 300, width: 200, height: 100), in: bounds)
        XCTAssertEqual(result.frame.minX, 16, accuracy: 0.001)
    }

    func testSnapsToScreenCenterAxis() {
        let result = engine.snap(CGRect(x: 710, y: 300, width: 20, height: 100), in: bounds)
        XCTAssertEqual(result.frame.midX, 720, accuracy: 0.001)
        XCTAssertTrue(result.guides.contains { $0.position == 720 })
    }

    func testSnapsEdgesToSiblingWidget() {
        let sibling = CGRect(x: 300, y: 200, width: 240, height: 140)
        let result = engine.snap(
            CGRect(x: 303, y: 600, width: 200, height: 100), in: bounds, siblings: [sibling]
        )
        XCTAssertEqual(result.frame.minX, 300, accuracy: 0.001)
        XCTAssertTrue(result.guides.contains { $0.orientation == .vertical && $0.position == 300 })
    }

    func testDoesNotSnapBeyondThreshold() {
        // y is chosen so neither the top, mid nor bottom edge is near a guide either.
        let frame = CGRect(x: 40, y: 300, width: 200, height: 100)
        let result = engine.snap(frame, in: bounds)
        XCTAssertEqual(result.frame, frame)
        XCTAssertTrue(result.guides.isEmpty)
    }

    func testGridSnapsOnlyWhenNoGuideMatches() {
        var grid = WidgetSnapEngine()
        grid.gridSize = 8
        let result = grid.snap(CGRect(x: 401, y: 301, width: 200, height: 100), in: bounds)
        XCTAssertEqual(result.frame.minX, 400, accuracy: 0.001)
        XCTAssertEqual(result.frame.minY, 304, accuracy: 0.001)
    }

    func testClampsOversizedResizeAndMinimumSize() {
        let tiny = engine.clampResize(
            CGRect(x: 100, y: 100, width: 20, height: 20), in: bounds
        )
        XCTAssertEqual(tiny.width, WidgetGeometry.minimumSize.width)
        XCTAssertEqual(tiny.height, WidgetGeometry.minimumSize.height)

        let huge = engine.clampResize(
            CGRect(x: 1400, y: 880, width: 3000, height: 3000), in: bounds
        )
        XCTAssertEqual(huge.width, bounds.width)
        XCTAssertEqual(huge.height, bounds.height)
        XCTAssertEqual(huge.minX, 0)
        XCTAssertEqual(huge.minY, 0)
    }

    func testSnapKeepsAWidgetInsideTheWorkArea() {
        let result = engine.snap(CGRect(x: 1400, y: 895, width: 200, height: 100), in: bounds)
        XCTAssertEqual(result.frame.maxX, bounds.maxX, accuracy: 0.001)
        XCTAssertEqual(result.frame.maxY, bounds.maxY, accuracy: 0.001)
    }

    func testSiblingCenterAlignmentProducesGuide() {
        let sibling = CGRect(x: 500, y: 200, width: 80, height: 140)
        let result = engine.snap(
            CGRect(x: 500, y: 500, width: 200, height: 100), in: bounds, siblings: [sibling]
        )
        XCTAssertEqual(result.frame.minX, 500, accuracy: 0.001)
        XCTAssertTrue(result.guides.contains { $0.orientation == .vertical && $0.position == 500 })
    }
}

final class WidgetGeometryTests: XCTestCase {
    func testBottomRightWidgetKeepsItsEdgeDistancesOnASmallerDisplay() {
        let old = CGRect(x: 0, y: 0, width: 3840, height: 2160)
        let new = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let geometry = WidgetGeometry(
            frame: CGRect(x: 3600, y: 2000, width: 200, height: 120),
            anchor: .bottomRight
        )
        let moved = geometry.reanchored(from: old, to: new)
        XCTAssertEqual(new.maxX - moved.frame.maxX, 40, accuracy: 0.001)
        XCTAssertEqual(new.maxY - moved.frame.maxY, 40, accuracy: 0.001)
        XCTAssertTrue(new.contains(moved.frame))
    }

    func testCenterAnchorKeepsCenterOffset() {
        let old = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let new = CGRect(x: 100, y: 50, width: 1280, height: 800)
        let geometry = WidgetGeometry(
            frame: CGRect(x: 800, y: 400, width: 200, height: 120),
            anchor: .center
        )
        let moved = geometry.reanchored(from: old, to: new)
        XCTAssertEqual(moved.frame.midX - new.midX, -60, accuracy: 0.001)
        XCTAssertEqual(moved.frame.midY - new.midY, -80, accuracy: 0.001)
    }

    func testGeometryClampsToWorkAreaAndNormalizesScale() {
        let geometry = WidgetGeometry(
            frame: CGRect(x: -100, y: 900, width: 50, height: 50),
            contentScale: 6
        )
        let clamped = geometry.clamped(to: CGRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertEqual(clamped.width, WidgetGeometry.minimumSize.width)
        XCTAssertEqual(clamped.height, WidgetGeometry.minimumSize.height)
        XCTAssertEqual(clamped.x, 0)
        XCTAssertEqual(clamped.y, 600 - clamped.height)
        XCTAssertEqual(clamped.contentScale, 2.5)
    }

    func testGeometryRoundTripsThroughJSON() throws {
        let geometry = WidgetGeometry(
            frame: CGRect(x: 12, y: 34, width: 320, height: 180),
            anchor: .centerRight, contentScale: 1.4, isLocked: true,
            zIndex: 7, windowLevel: .floatingAboveApps
        )
        let data = try JSONEncoder().encode(geometry)
        let decoded = try JSONDecoder().decode(WidgetGeometry.self, from: data)
        XCTAssertEqual(decoded, geometry)
    }

    func testLegacyOrPartialGeometryDecodesWithDefaults() throws {
        let json = #"{"x": 10, "y": 20, "width": 300, "height": 150}"#
        let decoded = try JSONDecoder().decode(WidgetGeometry.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.anchor, .topLeft)
        XCTAssertEqual(decoded.contentScale, 1)
        XCTAssertFalse(decoded.isLocked)
        XCTAssertEqual(decoded.zIndex, 0)
        XCTAssertEqual(decoded.windowLevel, .desktop)
    }

    func testDocumentKeyedByDisplayAndFallback() {
        var document = WidgetLayoutDocument()
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let geometry = WidgetGeometry(frame: CGRect(x: 10, y: 20, width: 200, height: 100))
        document.set(geometry, for: "clock", display: "display-a", displayFrame: frame)
        XCTAssertEqual(document.geometry(for: "clock", display: "display-a"), geometry)
        XCTAssertNil(document.geometry(for: "clock", display: "display-b"))

        document.fallback.widgets["clock"] = geometry
        XCTAssertEqual(document.geometry(for: "clock", display: "display-b"), geometry)
    }

    func testReanchorOnlyRunsForChangedDisplays() {
        let old = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let new = CGRect(x: 0, y: 0, width: 1440, height: 900)
        var document = WidgetLayoutDocument()
        document.set(
            WidgetGeometry(frame: CGRect(x: 1700, y: 900, width: 180, height: 120), anchor: .bottomRight),
            for: "clock", display: "a", displayFrame: old
        )
        document.reanchor(to: ["a": new])
        let moved = document.geometry(for: "clock", display: "a")
        XCTAssertEqual(new.maxX - (moved?.frame.maxX ?? 0), 40, accuracy: 0.001)
        XCTAssertEqual(document.displays["a"]?.displayFrame, new)
    }

    func testStoreWritesAndReadsAtomically() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-layout-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("widget-layout.json")
        let store = WidgetLayoutStore(url: url)
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let geometry = WidgetGeometry(frame: CGRect(x: 100, y: 120, width: 240, height: 160), isLocked: true)
        XCTAssertTrue(store.set(geometry, for: "weather", display: "display-1", displayFrame: frame))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let reloaded = WidgetLayoutStore(url: url)
        XCTAssertEqual(reloaded.geometry(for: "weather", display: "display-1"), geometry)
    }
}
