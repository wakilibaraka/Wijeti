import CoreGraphics
import XCTest
@testable import WijetiCore

/// The resolver must be deterministic, keep card sizes, stay inside the area and avoid both
/// other widgets and the protected zones.
final class WidgetLayoutSolverTests: XCTestCase {
    let area = CGRect(x: 20, y: 20, width: 1000, height: 700)

    private func card(_ id: String, _ width: CGFloat = 240, _ height: CGFloat = 140,
                      preferred: CGRect? = nil) -> LayoutCandidate {
        LayoutCandidate(
            id: id,
            size: CGSize(width: width, height: height),
            preferred: preferred
        )
    }

    func testAFreePreferredFrameIsKept() {
        let preferred = CGRect(x: 60, y: 60, width: 240, height: 140)
        let solution = WidgetLayoutSolver.solve(
            candidates: [card("a", preferred: preferred)],
            in: area
        )
        XCTAssertEqual(solution.frames["a"], preferred)
        XCTAssertTrue(solution.unresolved.isEmpty)
    }

    func testTwoWidgetsAskingForTheSameFrameDoNotOverlap() {
        let preferred = CGRect(x: 60, y: 60, width: 240, height: 140)
        let solution = WidgetLayoutSolver.solve(
            candidates: [card("a", preferred: preferred), card("b", preferred: preferred)],
            in: area
        )
        guard let a = solution.frames["a"], let b = solution.frames["b"] else {
            return XCTFail("both widgets must be placed")
        }
        XCTAssertFalse(a.intersects(b))
        XCTAssertTrue(area.insetBy(dx: -0.5, dy: -0.5).contains(a))
        XCTAssertTrue(area.insetBy(dx: -0.5, dy: -0.5).contains(b))
        XCTAssertTrue(solution.unresolved.isEmpty)
    }

    func testAWidgetInAProtectedZoneIsMovedOut() {
        let zone = DesktopSafeArea.depthClockZone(in: area)
        let inside = CGRect(x: zone.midX - 100, y: zone.minY + 10, width: 200, height: 120)
        let solution = WidgetLayoutSolver.solve(
            candidates: [card("clock-ish", preferred: inside)],
            in: area,
            avoiding: [zone]
        )
        let placed = try! XCTUnwrap(solution.frames["clock-ish"])
        XCTAssertFalse(zone.intersects(placed))
    }

    func testTheSameInputProducesTheSameLayout() {
        let preferred = CGRect(x: 40, y: 40, width: 240, height: 140)
        let candidates = [
            card("c", preferred: preferred),
            card("a", preferred: preferred),
            card("b", preferred: preferred),
        ]
        let first = WidgetLayoutSolver.solve(candidates: candidates, in: area)
        let second = WidgetLayoutSolver.solve(candidates: candidates.reversed(), in: area)
        XCTAssertEqual(first, second)
    }

    func testLockedWidgetsAreClampedButNeverMoved() {
        let preferred = CGRect(x: 60, y: 60, width: 240, height: 140)
        let locked = LayoutCandidate(
            id: "locked",
            size: CGSize(width: 240, height: 140),
            preferred: preferred,
            isLocked: true
        )
        let solution = WidgetLayoutSolver.solve(
            candidates: [locked, card("intruder", preferred: preferred)],
            in: area
        )
        XCTAssertEqual(solution.frames["locked"], preferred)
        XCTAssertFalse(solution.frames["intruder"]!.intersects(preferred))
    }

    func testCrowdingReportsUnresolvedRatherThanScalingCardsDown() {
        // Five 400×300 cards cannot fit the 1000×700 area with 16 pt gutters at full size.
        let candidates = (0..<5).map { index in
            card("card-\(index)", 400, 300)
        }
        let solution = WidgetLayoutSolver.solve(candidates: candidates, in: area)
        XCTAssertEqual(solution.frames.count, 5)
        for (id, frame) in solution.frames {
            XCTAssertEqual(frame.size, CGSize(width: 400, height: 300), "\(id) kept its size")
            XCTAssertTrue(area.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(id) stayed inside")
        }
        XCTAssertFalse(solution.unresolved.isEmpty)
    }

    func testANudgedCardStaysOnItsOwnRailNearItsOwnSlot() {
        // A card on the right rail collides with a blocker above it. It must step down that
        // same rail, not jump to the left edge of the display.
        let blocker = LayoutCandidate(
            id: "blocker",
            size: CGSize(width: 240, height: 200),
            preferred: CGRect(x: 760, y: 20, width: 240, height: 200)
        )
        let nudged = LayoutCandidate(
            id: "keep-awake",
            size: CGSize(width: 240, height: 88),
            preferred: CGRect(x: 760, y: 180, width: 240, height: 88)
        )
        let solution = WidgetLayoutSolver.solve(
            candidates: [blocker, nudged],
            in: area
        )
        guard let placed = solution.frames["keep-awake"] else {
            return XCTFail("the nudged card must be placed")
        }
        XCTAssertEqual(placed.maxX, area.maxX, "it stays on the right rail, flush to the safe edge")
        XCTAssertEqual(placed.minY, 244, "the nearest free 16 pt grid slot below the blocker")
        XCTAssertFalse(placed.intersects(solution.frames["blocker"]!))
        XCTAssertGreaterThanOrEqual(
            placed.minY - solution.frames["blocker"]!.maxY,
            WidgetLayoutSolver.gutter,
            "the 16 pt gutter is respected"
        )
    }

    func testTheLeftAndRightRailsAreBothAvailable() {
        let solution = WidgetLayoutSolver.solve(
            candidates: [
                card("left", preferred: CGRect(x: 20, y: 40, width: 200, height: 100)),
                card("right", preferred: CGRect(x: 800, y: 40, width: 200, height: 100)),
            ],
            in: area
        )
        XCTAssertEqual(solution.frames["left"]?.minX, 20)
        XCTAssertEqual(solution.frames["right"]?.maxX, 1020)
    }
}
