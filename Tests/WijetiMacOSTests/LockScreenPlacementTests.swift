import XCTest
import WijetiCore
@testable import WijetiMacOS

/// Where the card stack may sit on a screen of a given size.
final class LockScreenPlacementTests: XCTestCase {
    private let canvas = CGSize(width: 1000, height: 700)
    private let stack = CGSize(width: 220, height: 420)

    private func centre(_ layout: LockScreenLayout, stack: CGSize? = nil) -> CGPoint {
        LockScreenPlacement.centre(for: layout, stack: stack ?? self.stack, canvas: canvas)
    }

    /// A tall vertical stack dragged to the top of the screen must not climb over the clock.
    func testStackIsPushedBelowTheClock() {
        let point = centre(LockScreenLayout(anchorX: 0.5, anchorY: 0.05, stacksVertically: true))
        XCTAssertGreaterThanOrEqual(point.y - stack.height / 2, canvas.height * 0.22 - 0.5)
    }

    /// Nor may it sink into the password field.
    func testStackIsKeptAboveThePasswordField() {
        let point = centre(LockScreenLayout(anchorX: 0.5, anchorY: 0.99, stacksVertically: true))
        XCTAssertLessThanOrEqual(point.y + stack.height / 2, canvas.height * 0.86 + 0.5)
    }

    func testStackStaysInsideTheWidth() {
        let wide = CGSize(width: 700, height: 120)
        let right = centre(LockScreenLayout(anchorX: 0.99), stack: wide)
        XCTAssertLessThanOrEqual(right.x + wide.width / 2, canvas.width - LockScreenPlacement.margin + 0.5)
        let left = centre(LockScreenLayout(anchorX: 0.01), stack: wide)
        XCTAssertGreaterThanOrEqual(left.x - wide.width / 2, LockScreenPlacement.margin - 0.5)
    }

    /// A stack taller than the free band is centred in it instead of overhanging either end.
    func testAnOversizedStackIsCentredInTheBand() {
        let tall = CGSize(width: 220, height: 900)
        let point = centre(LockScreenLayout(anchorY: 0.99, stacksVertically: true), stack: tall)
        let bandTop = canvas.height * 0.22
        let bandBottom = canvas.height * 0.86
        XCTAssertEqual(point.y, (bandTop + bandBottom) / 2, accuracy: 0.5)
    }

    /// The scale is part of the size the stack is clamped by.
    func testScaleIsAccountedFor() {
        let layout = LockScreenLayout(anchorX: 0.99, anchorY: 0.5, scale: 1.5)
        let point = centre(layout)
        XCTAssertLessThanOrEqual(
            point.x + stack.width * 1.5 / 2,
            canvas.width - LockScreenPlacement.margin + 0.5
        )
    }
}
