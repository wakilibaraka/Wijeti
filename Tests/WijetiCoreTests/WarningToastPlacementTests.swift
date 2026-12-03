import CoreGraphics
import XCTest
@testable import WijetiCore

/// The desktop warning is a top-center pill now: 12 pt under the visible frame's top edge,
/// clear of the menu bar, the notch and the Dock.
final class WarningToastPlacementTests: XCTestCase {
    // A 1710 × 1112 display; the work area stops 60 pt above the bottom because the Dock is up.
    let screen = CGRect(x: 0, y: 0, width: 1710, height: 1112)
    let visible = CGRect(x: 0, y: 60, width: 1710, height: 1012)
    let toast = CGSize(width: 520, height: 44)
    let toastSizeTall = CGSize(width: 420, height: 260)

    func testThePillSitsTwelvePointsBelowTheVisibleTopEdge() {
        let origin = WarningToastPlacement.topOrigin(toastSize: toast, visibleFrame: visible)
        XCTAssertEqual(origin.y, visible.maxY - toast.height - WarningToastPlacement.topGap)
        XCTAssertEqual(origin.x, visible.midX - toast.width / 2)
    }

    func testThePillIsCenteredOnTheDisplay() {
        let origin = WarningToastPlacement.topOrigin(toastSize: toast, visibleFrame: visible)
        XCTAssertEqual(origin.x + toast.width / 2, visible.midX)
    }

    func testThePillNeverReachesTheDock() {
        let origin = WarningToastPlacement.topOrigin(toastSize: toast, visibleFrame: visible)
        XCTAssertGreaterThan(origin.y, visible.maxY / 2)
        XCTAssertGreaterThan(origin.y, visible.minY)
    }

    func testAShortDisplayStillStartsThePillInsideTheScreen() {
        let shortScreen = CGRect(x: 0, y: 0, width: 1440, height: 60)
        let small = CGSize(width: 420, height: 30)
        let origin = WarningToastPlacement.topOrigin(toastSize: small, visibleFrame: shortScreen)
        XCTAssertLessThanOrEqual(origin.y + small.height, shortScreen.maxY)
        XCTAssertGreaterThanOrEqual(origin.y, shortScreen.minY)
    }

    func testAPillTallerThanTheScreenStillStartsAtTheTopEdge() {
        // Nothing can make an oversized pill fit; it must not be pushed below the screen.
        let shortScreen = CGRect(x: 0, y: 0, width: 1440, height: 60)
        let origin = WarningToastPlacement.topOrigin(
            toastSize: toastSizeTall, visibleFrame: shortScreen
        )
        XCTAssertEqual(origin.y, shortScreen.minY + 4)
    }

    // The old bottom placement stays available for the dock warning path; it must keep its gap.
    func testTheLegacyBottomPlacementStillClearsTheWorkArea() {
        let origin = WarningToastPlacement.origin(
            toastSize: toast, screen: screen, visibleFrame: visible
        )
        XCTAssertEqual(origin.y, visible.minY + WarningToastPlacement.gap)
    }
}
