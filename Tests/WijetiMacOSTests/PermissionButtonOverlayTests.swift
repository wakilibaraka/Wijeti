import AppKit
import XCTest
@testable import WijetiMacOS

@MainActor
final class PermissionButtonOverlayTests: XCTestCase {
    func testAllowButtonPanelAcceptsClicksWhileCanvasRemainsClickThrough() {
        let canvas = DesktopWindow(frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        XCTAssertTrue(canvas.ignoresMouseEvents)

        let panel = PermissionOverlayPanel.make()
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(panel.isOpaque)
    }

    func testPanelFrameSitsInsideCardBottomRightInScreenCoordinates() {
        let frame = PermissionButtonPlacement.panelFrame(
            cardFrame: CGRect(x: 100, y: 50, width: 240, height: 120),
            scale: 1,
            buttonSize: CGSize(width: 100, height: 24),
            canvasHeight: 900,
            windowFrame: CGRect(x: 20, y: 40, width: 1440, height: 900),
            inset: 6
        )
        XCTAssertEqual(frame.width, 100)
        XCTAssertEqual(frame.height, 24)
        // Card bottom in Cocoa screen coordinates is 40 + (900 - 170) = 770.
        XCTAssertEqual(frame.minY, 776, "button sits 6 pt above the card's bottom edge")
        XCTAssertEqual(frame.maxY, 800)
        XCTAssertEqual(frame.minX, 254, "20 + 100 + 240 - 100 - 6")
    }
}
