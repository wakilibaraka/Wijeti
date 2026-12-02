import CoreGraphics
import XCTest
@testable import WijetiCore

/// The desktop warning's placement: it has to float clear of the dock band, not sit on it.
final class WarningToastPlacementTests: XCTestCase {
    // A 1710 × 1112 display; the work area stops 60 pt above the bottom because the Dock is up.
    let screen = CGRect(x: 0, y: 0, width: 1710, height: 1112)
    let visible = CGRect(x: 0, y: 60, width: 1710, height: 1012)
    let toast = CGSize(width: 420, height: 69)

    func testTheToastKeepsAGapOverTheWorkArea() {
        let origin = WarningToastPlacement.origin(toastSize: toast, screen: screen, visibleFrame: visible)
        XCTAssertEqual(origin.y, visible.minY + WarningToastPlacement.gap)
        XCTAssertEqual(origin.x, visible.midX - toast.width / 2)
    }

    func testATallerDockBandLiftsTheToastHigher() {
        // KatiKati reports a dock that reaches 90 pt up the display; the toast clears *it*.
        let origin = WarningToastPlacement.origin(
            toastSize: toast, screen: screen, visibleFrame: visible, dockTop: 90
        )
        XCTAssertEqual(origin.y, 90 + WarningToastPlacement.gap)
        XCTAssertGreaterThan(origin.y, visible.minY + WarningToastPlacement.gap)
    }

    func testAShortDisplayStillShowsTheWholeToast() {
        let shortScreen = CGRect(x: 0, y: 0, width: 1440, height: 300)
        let origin = WarningToastPlacement.origin(
            toastSize: toastSizeTall, screen: shortScreen, visibleFrame: shortScreen, dockTop: 120
        )
        XCTAssertLessThanOrEqual(origin.y + toastSizeTall.height, shortScreen.maxY)
        XCTAssertGreaterThanOrEqual(origin.y, shortScreen.minY)
    }

    let toastSizeTall = CGSize(width: 420, height: 260)
}
