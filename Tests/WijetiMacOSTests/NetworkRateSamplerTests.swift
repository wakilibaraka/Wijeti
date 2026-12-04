import XCTest
@testable import WijetiMacOS

/// The interface-counter delta rules, without touching a real interface: the first read has no
/// interval to divide, a too-soon read must answer with the last good rate instead of `nil`, and a
/// counter that wrapped must not produce a negative speed.
final class NetworkRateSamplerTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testTheFirstReadCannotHaveARate() {
        let sampler = NetworkRateSampler()
        let rates = sampler.evaluate(totals: (1_000, 200), now: start)
        XCTAssertNil(rates.down)
        XCTAssertNil(rates.up)
    }

    func testASecondReadDividesByTheElapsedInterval() {
        let sampler = NetworkRateSampler()
        _ = sampler.evaluate(totals: (1_000, 200), now: start)
        let rates = sampler.evaluate(totals: (1_000 + 2_048, 200 + 1_024), now: start.addingTimeInterval(2))
        XCTAssertEqual(rates.down ?? -1, 1_024, accuracy: 0.001)
        XCTAssertEqual(rates.up ?? -1, 512, accuracy: 0.001)
    }

    /// The bug a packaged run found: a second consumer reading inside the same second used to
    /// reset the baseline, so the desktop card stayed on "Measuring…" while the library preview
    /// walked the catalog.
    func testATooSoonReadKeepsTheLastGoodRateAndTheOlderBaseline() {
        let sampler = NetworkRateSampler()
        _ = sampler.evaluate(totals: (1_000, 0), now: start)
        _ = sampler.evaluate(totals: (3_000, 0), now: start.addingTimeInterval(1))
        let soon = sampler.evaluate(totals: (3_100, 0), now: start.addingTimeInterval(1.05))
        XCTAssertEqual(soon.down ?? -1, 2_000, accuracy: 0.001,
                       "a too-soon read must repeat the last rate, not blank the card")

        // The next real interval measures from the older accepted baseline, so no bytes are lost.
        let later = sampler.evaluate(totals: (5_000, 0), now: start.addingTimeInterval(2))
        XCTAssertEqual(later.down ?? -1, 2_000, accuracy: 0.001)
    }

    func testAWrappedCounterReportsZeroRatherThanANegativeSpeed() {
        let sampler = NetworkRateSampler()
        _ = sampler.evaluate(totals: (9_000, 9_000), now: start)
        let rates = sampler.evaluate(totals: (10, 10), now: start.addingTimeInterval(1))
        XCTAssertEqual(rates.down, 0)
        XCTAssertEqual(rates.up, 0)
    }
}
