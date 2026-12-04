import XCTest
@testable import WijetiMacOS

/// The library's minimum size has to keep a full card column readable. This pins the numbers the
/// audit relied on instead of leaving them as prose in `AppMetrics`.
final class LibraryLayoutTests: XCTestCase {
    func testMinimumWindowStillFitsOneCardColumn() {
        XCTAssertGreaterThanOrEqual(
            AppMetrics.libraryMinimum.width,
            AppMetrics.libraryCardMinimumWidth + AppMetrics.paneGutter * 2,
            "the minimum width would clip the only card column"
        )
    }

    /// At the minimum the window is narrower than the side-by-side threshold, so the inspector
    /// takes over the content area rather than squeezing the grid.
    func testMinimumWindowUsesTheCompactLayout() {
        XCTAssertLessThan(AppMetrics.libraryMinimum.width, AppMetrics.librarySideBySideMinimum)
        XCTAssertGreaterThan(AppMetrics.libraryMinimum.width, 0)
        XCTAssertGreaterThan(AppMetrics.libraryMinimum.height, 0)
    }

    func testGridMinimumMatchesTheCardMetric() {
        // The gallery's `GridItem(.adaptive(minimum: 220, …))` and the metric must not drift:
        // a wider grid minimum than the metric would clip inside the minimum window again.
        XCTAssertEqual(AppMetrics.libraryCardMinimumWidth, 220)
    }
}
