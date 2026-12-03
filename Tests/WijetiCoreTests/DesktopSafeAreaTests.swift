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

    func testProtectedZonesOnlyExistWhileDepthIsActive() {
        let area = CGRect(x: 0, y: 0, width: 1200, height: 800)
        XCTAssertTrue(DesktopSafeArea.protectedZones(in: area, depthActive: false).isEmpty)
        let zones = DesktopSafeArea.protectedZones(in: area, depthActive: true)
        XCTAssertEqual(zones.count, 2)
        XCTAssertTrue(zones[0].contains(CGPoint(x: area.midX, y: 40)))
        XCTAssertTrue(zones[1].contains(CGPoint(x: area.midX, y: area.maxY - 40)))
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
