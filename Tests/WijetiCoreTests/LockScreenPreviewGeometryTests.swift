import CoreGraphics
import XCTest
@testable import WijetiCore

final class LockScreenPreviewGeometryTests: XCTestCase {
    private let display = CGSize(width: 1710, height: 1112)
    private let canvas = CGSize(width: 1200, height: 820)

    func testFitKeepsTheDisplayAspectRatio() {
        let geometry = LockScreenPreviewGeometry(display: display, canvas: canvas, zoom: 1)
        // 1200/1710 = 0.7018 is the tighter constraint; height would allow 0.7374.
        XCTAssertEqual(Double(geometry.fit), 1200.0 / 1710.0, accuracy: 0.0001)
        XCTAssertEqual(Double(geometry.screenSize.width), 1200, accuracy: 0.5)
        XCTAssertEqual(
            Double(geometry.screenSize.height / geometry.screenSize.width),
            1112.0 / 1710.0,
            accuracy: 0.0001
        )
    }

    func testZoomScalesTheWholePreviewAndSizesTheCardsWithIt() {
        let layoutScale = 1.05
        let fit = LockScreenPreviewGeometry(display: display, canvas: canvas, zoom: 1)
        let oneFifty = LockScreenPreviewGeometry(display: display, canvas: canvas, zoom: 1.5)
        let twoHundred = LockScreenPreviewGeometry(display: display, canvas: canvas, zoom: 2)

        XCTAssertEqual(Double(oneFifty.screenSize.width), Double(fit.screenSize.width) * 1.5, accuracy: 0.5)
        XCTAssertEqual(Double(twoHundred.screenSize.width), Double(fit.screenSize.width) * 2, accuracy: 0.5)

        XCTAssertEqual(
            Double(oneFifty.cardWidth(contentScale: layoutScale)),
            Double(fit.cardWidth(contentScale: layoutScale)) * 1.5,
            accuracy: 0.5
        )
        XCTAssertEqual(
            Double(twoHundred.cardWidth(contentScale: layoutScale)),
            Double(fit.cardWidth(contentScale: layoutScale)) * 2,
            accuracy: 0.5
        )
    }

    func testCardWidthIsTheSameFractionOfTheDisplayAtEveryZoom() {
        let layoutScale = 1.05
        let expected = 280.0 * layoutScale / 1710.0
        for zoom in [1.0, 1.5, 2.0] {
            let geometry = LockScreenPreviewGeometry(display: display, canvas: canvas, zoom: zoom)
            XCTAssertEqual(geometry.cardFraction(ofDisplay: layoutScale), expected, accuracy: 0.0001)
            XCTAssertEqual(
                Double(geometry.cardWidth(contentScale: layoutScale) / geometry.screenSize.width),
                expected,
                accuracy: 0.0001
            )
        }
    }

    func testTheMeasuredFitCardMatchesTheMaths() {
        // The studio on this Mac showed a 1042 pt wide display rect inside the canvas, and the
        // weather card measured 178 pt wide at 2x from a window capture.
        let canvas = CGSize(width: 1042 / (1042.0 / 1710.0), height: 1112)
        let geometry = LockScreenPreviewGeometry(display: display, canvas: canvas, zoom: 1)
        XCTAssertEqual(Double(geometry.fit), 1, accuracy: 0.0001)
        XCTAssertEqual(Double(geometry.cardWidth(contentScale: 1.05)), 294, accuracy: 0.5)

        let scrolled = LockScreenPreviewGeometry(
            display: display,
            canvas: CGSize(width: 1042 / (1042.0 / 1710.0), height: 1112),
            zoom: 2
        )
        XCTAssertEqual(Double(scrolled.cardWidth(contentScale: 1.05)), 588, accuracy: 1)
    }
}
