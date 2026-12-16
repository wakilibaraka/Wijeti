import CoreGraphics
import XCTest
@testable import WijetiCore

/// The shared safe area: visible frame minus KatiKati's published band and a 20 pt margin.
final class DesktopSafeAreaTests: XCTestCase {
    // 1440 × 900 display. `visibleFrame` already excludes a 25 pt menu bar and a 74 pt Dock.
    let visible = CGRect(x: 0, y: 74, width: 1440, height: 801)

    func testNoBandsLeavesAVisibleMarginOnEveryEdge() {
        let area = DesktopSafeArea.area(visible: visible, dockBands: [])
        XCTAssertEqual(area.minX, visible.minX + 20)
        XCTAssertEqual(area.minY, visible.minY + 20)
        XCTAssertEqual(area.maxX, visible.maxX - 20)
        XCTAssertEqual(area.maxY, visible.maxY - 20)
    }

    func testABottomDockBandLiftsTheSafeArea() {
        let band = DockBand(
            displayUUID: "display",
            rect: BridgeRect(x: 0, y: 74, width: 1440, height: 90),
            edge: "bottom"
        )
        let area = DesktopSafeArea.area(visible: visible, dockBands: [band])
        XCTAssertEqual(area.minY, visible.minY + 90 + 20)
        XCTAssertEqual(area.width, visible.width - 40)
    }

    func testARightDockBandNarrowsTheSafeArea() {
        let band = DockBand(
            displayUUID: "display",
            rect: BridgeRect(x: 1380, y: 74, width: 60, height: 801),
            edge: "right"
        )
        let area = DesktopSafeArea.area(visible: visible, dockBands: [band])
        XCTAssertEqual(area.maxX, visible.maxX - 60 - 20)
        XCTAssertEqual(area.height, visible.height - 40)
    }

    func testABandIsCappedSoOneBadValueCannotEatTheDesktop() {
        let band = DockBand(
            displayUUID: "display",
            rect: BridgeRect(x: 0, y: 74, width: 1440, height: 700),
            edge: "bottom"
        )
        let area = DesktopSafeArea.area(visible: visible, dockBands: [band])
        XCTAssertEqual(area.minY, visible.minY + DesktopSafeArea.maximumDockInset + 20)
        XCTAssertGreaterThan(area.height, 0)
    }

    func testAnAutoHidingBandReservesNothing() {
        let band = DockBand(
            displayUUID: "display",
            rect: BridgeRect(x: 0, y: 74, width: 1440, height: 90),
            edge: "bottom",
            autoHide: true
        )
        XCTAssertEqual(
            DesktopSafeArea.area(visible: visible, dockBands: [band]),
            DesktopSafeArea.area(visible: visible, dockBands: [])
        )
    }

    func testABandOnAnotherDisplayIsIgnored() {
        let band = DockBand(
            displayUUID: "other",
            rect: BridgeRect(x: 5000, y: 0, width: 1440, height: 90),
            edge: "bottom"
        )
        XCTAssertEqual(
            DesktopSafeArea.area(visible: visible, dockBands: [band]),
            DesktopSafeArea.area(visible: visible, dockBands: [])
        )
    }

    func testSideDeckAndEdgeBarBandsTrimTheirEdges() {
        let sideDeck = ClearanceBand(displayUUID: "display", surface: .sideDeck,
                                     rect: BridgeRect(x: 0, y: 74, width: 420, height: 801), edge: "left")
        let trimmed = DesktopSafeArea.area(visible: visible, dockBands: [], clearanceBands: [sideDeck])
        XCTAssertEqual(trimmed.minX, visible.minX + 160 + 20, "inset is capped at maximumDockInset")
        let edgeBar = ClearanceBand(displayUUID: "display", surface: .edgeBar,
                                    rect: BridgeRect(x: 1390, y: 300, width: 50, height: 400), edge: "right")
        let right = DesktopSafeArea.area(visible: visible, dockBands: [], clearanceBands: [edgeBar])
        XCTAssertEqual(right.maxX, visible.maxX - 50 - 20)
        let hidden = ClearanceBand(displayUUID: "display", surface: .sideDeck,
                                   rect: BridgeRect(x: 0, y: 74, width: 420, height: 801), edge: "left", autoHide: true)
        XCTAssertEqual(DesktopSafeArea.area(visible: visible, dockBands: [], clearanceBands: [hidden]),
                       DesktopSafeArea.area(visible: visible, dockBands: []))
    }

    func testDesktopBoxBandsBecomeProtectedZones() {
        let box = ClearanceBand(displayUUID: "display", surface: .desktopBox,
                                rect: BridgeRect(x: 100, y: 200, width: 300, height: 280),
                                identifier: "box-1")
        let degraded = DesktopSafeArea.area(visible: visible, dockBands: [], clearanceBands: [box])
        XCTAssertEqual(degraded, DesktopSafeArea.area(visible: visible, dockBands: []),
                       "a free-floating box never trims an edge")
        let zones = DesktopSafeArea.protectedZones(in: visible, depthActive: false, clearanceBands: [box])
        XCTAssertEqual(zones, [CGRect(x: 100, y: 200, width: 300, height: 280)])
    }

    func testProtectedZonesOnlyExistWhileDepthIsActive() {
        let area = CGRect(x: 0, y: 0, width: 1200, height: 800)
        XCTAssertTrue(DesktopSafeArea.protectedZones(in: area, depthActive: false).isEmpty)
        let zones = DesktopSafeArea.protectedZones(in: area, depthActive: true)
        XCTAssertEqual(zones.count, 2)
        XCTAssertTrue(zones[0].contains(CGPoint(x: area.midX, y: 40)))
        XCTAssertTrue(zones[1].contains(CGPoint(x: area.midX, y: area.maxY - 40)))
    }

    func testTwoDisplaysKeepTheirOwnFolderBoxObstacles() {
        let builtInFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let externalFrame = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let builtInVisible = CGRect(x: 0, y: 74, width: 1440, height: 801)
        let externalVisible = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
        let boxes = [
            ClearanceBand(displayUUID: "built-in", surface: .desktopBox,
                          rect: BridgeRect(x: 100, y: 200, width: 300, height: 280), identifier: "built-in-box"),
            ClearanceBand(displayUUID: "external", surface: .desktopBox,
                          rect: BridgeRect(x: -1500, y: 300, width: 320, height: 240), identifier: "external-box"),
            ClearanceBand(displayUUID: "external", surface: .desktopBox,
                          rect: BridgeRect(x: -1500, y: 300, width: 320, height: 240), autoHide: true, identifier: "hidden"),
        ]
        let builtInArea = DesktopSafeArea.area(visible: builtInVisible, dockBands: [], clearanceBands: boxes)
        let externalArea = DesktopSafeArea.area(visible: externalVisible, dockBands: [], clearanceBands: boxes)
        let builtInLocal = DesktopSafeArea.desktopBoxObstaclesLocal(boxes, screenFrame: builtInFrame, safeArea: builtInArea)
        let externalLocal = DesktopSafeArea.desktopBoxObstaclesLocal(boxes, screenFrame: externalFrame, safeArea: externalArea)
        XCTAssertEqual(builtInLocal.count, 1)
        XCTAssertEqual(externalLocal.count, 1, "an auto-hiding box and the other display's box must not leak in")
        XCTAssertEqual(builtInLocal[0].origin.x, 100 - builtInArea.minX, accuracy: 0.01)
        XCTAssertEqual(externalLocal[0].origin.x, -1500 - externalArea.minX, accuracy: 0.01)
        XCTAssertFalse(builtInLocal[0].intersects(externalLocal[0]))

        let builtInZones = DesktopSafeArea.clearanceObstacles(
            safeArea: builtInArea, screenFrame: builtInFrame, clearanceBands: boxes, depthActive: false
        )
        XCTAssertEqual(builtInZones, builtInLocal)
        let externalZones = DesktopSafeArea.clearanceObstacles(
            safeArea: externalArea, screenFrame: externalFrame, clearanceBands: boxes, depthActive: false
        )
        XCTAssertEqual(externalZones, externalLocal)
    }

    func testSolverMovesAWebCardClearOfAFolderBoxAndKeepsALockedCard() {
        let area = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let box = CGRect(x: 420, y: 260, width: 300, height: 280)
        let proposed = CGRect(x: 440, y: 280, width: 260, height: 160)
        let moved = WidgetLayoutSolver.resolvePreferred(
            id: "community-card", proposed: proposed, in: area, avoiding: [box]
        )
        XCTAssertFalse(moved.intersects(box))
        XCTAssertEqual(moved.size, proposed.size)
        XCTAssertTrue(area.contains(moved))

        let locked = WidgetLayoutSolver.resolvePreferred(
            id: "locked-card", proposed: proposed, in: area, avoiding: [box], isLocked: true
        )
        XCTAssertEqual(locked, proposed, "a user-pinned card keeps its chosen frame")
    }

    func testClampKeepsAWidgetInside() {
        let area = CGRect(x: 20, y: 20, width: 400, height: 300)
        let outside = CGRect(x: 380, y: 280, width: 200, height: 100)
        let clamped = DesktopSafeArea.clamp(outside, to: area)
        XCTAssertEqual(clamped.maxX, area.maxX)
        XCTAssertEqual(clamped.maxY, area.maxY)
        XCTAssertEqual(clamped.size, outside.size)
    }
}
