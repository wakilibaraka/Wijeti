import CoreGraphics
import XCTest
@testable import WijetiCore

/// The dock-clearance contract and the placement invariants that depend on it.
///
/// KatiKati publishes its dock band; both apps trim the work area with the same
/// `WidgetPlacementRules`, and the native layout must never put a card behind the dock or on
/// top of another card unless the user forced it.
final class WidgetPlacementTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    private func band(_ rect: CGRect, edge: String = "bottom", autoHide: Bool = false,
                      uuid: String = "display-1") -> DockBand {
        DockBand(displayUUID: uuid, rect: BridgeRect(rect), edge: edge, autoHide: autoHide)
    }

    // MARK: - Work area

    /// KatiKati's band is reported, never reserved. Reserving it used to shrink the desktop, and the
    /// layout then scaled cards into what was left, which moved and hid them; the warning replaces it.
    func testDockBandDoesNotShrinkTheWorkArea() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 826)
        let area = WidgetWorkArea.area(screen: screen, visible: visible)
        XCTAssertEqual(area, visible, "a published dock band must not take desktop away")
        XCTAssertEqual(
            WidgetWorkArea.area(screen: screen, visible: screen),
            screen,
            "no band, no change"
        )
    }

    /// What the warning is built on: a card sitting in the band is covered, one above it is not.
    func testCardInsideTheBandIsReportedCovered() {
        let bands = [band(CGRect(x: 0, y: 0, width: 1440, height: 72))]
        let inBand = CGRect(x: 400, y: 10, width: 200, height: 120)
        let above = CGRect(x: 400, y: 200, width: 200, height: 120)
        XCTAssertGreaterThan(
            WidgetWorkArea.coveredHeight(of: inBand, bands: bands, screen: screen),
            0,
            "a card low enough to sit behind the dock is what the toast quotes"
        )
        XCTAssertEqual(WidgetWorkArea.coveredHeight(of: above, bands: bands, screen: screen), 0)
    }

    func testCoveredReportsOnlyVisibleBandsOnThisDisplay() {
        let bands = [band(CGRect(x: 0, y: 0, width: 1440, height: 72))]
        let behind = CGRect(x: 400, y: 10, width: 200, height: 120)
        let clear = CGRect(x: 400, y: 200, width: 200, height: 120)
        XCTAssertEqual(WidgetWorkArea.coveredHeight(of: behind, bands: bands, screen: screen), 62, accuracy: 0.001)
        XCTAssertEqual(WidgetWorkArea.coveredHeight(of: clear, bands: bands, screen: screen), 0)
        XCTAssertFalse(WidgetPlacementRules.isCovered(
            BridgeRect(clear), by: [band(CGRect(x: 0, y: 0, width: 1440, height: 72), autoHide: true)],
            on: BridgeRect(screen)
        ))
    }

    /// The real numbers from this Mac: KatiKati's dock is 46 pt tall, 1062 pt wide, 2 pt off the
    /// bottom edge. A card whose lower edge reaches into it is reported; one just above is not.
    func testWarningFindsOnlyTheCardsUnderTheDock() {
        let bands = [band(CGRect(x: 297, y: 2, width: 1062, height: 46),
                          uuid: "37D8832A-2D66-02CA-B9F7-8F30A301B230")]
        let frames = [
            (id: "calendar", rect: CGRect(x: 0, y: 126, width: 280, height: 200)),
            (id: "music", rect: CGRect(x: 700, y: 10, width: 280, height: 160)),
            (id: "weather", rect: CGRect(x: 700, y: 300, width: 280, height: 120)),
        ]
        XCTAssertEqual(
            WidgetPlacementWarning.widgetsUnderDock(frames, bands: bands, screen: screen),
            ["music"]
        )
        XCTAssertEqual(
            WidgetPlacementWarning.widgetsUnderDock(frames, bands: [], screen: screen),
            [],
            "no published dock, nothing to warn about"
        )
    }

    // MARK: - Layout invariants

    /// The layout the app actually runs: every shipped kind inside the dock-trimmed work area.
    func testEveryKindStaysInsideAndNeverIntersects() {
        let workArea = NativeWidgetSize(width: 1440, height: 826)
        assertSpread(workArea)
    }

    /// The smaller work area minus a 74 pt dock band, with the full pack.
    func testEveryKindFitsTheSmallWorkAreaMinusTheDockBand() {
        assertSpread(NativeWidgetSize(width: 1024, height: 546))
    }

    /// A canvas smaller than a single card must still contain it, scaled.
    func testTinyCanvasStillContainsEveryCard() {
        assertSpread(NativeWidgetSize(width: 480, height: 320))
    }

    func testStackModeOverlapsWhileStayingInside() {
        let canvas = NativeWidgetSize(width: 1440, height: 826)
        let placements = NativeWidgetLayout.placements(
            for: NativeWidgetKind.allCases, canvas: canvas, overlap: .stack
        )
        XCTAssertEqual(placements.count, NativeWidgetKind.allCases.count)
        for card in placements {
            XCTAssertGreaterThanOrEqual(card.x, 0)
            XCTAssertGreaterThanOrEqual(card.y, 0)
            XCTAssertLessThanOrEqual(card.x + card.width, canvas.width + 0.001)
            XCTAssertLessThanOrEqual(card.y + card.height, canvas.height + 0.001)
        }
        let overlapping = placements.enumerated().contains { index, a in
            placements.dropFirst(index + 1).contains { b in
                a.x < b.x + b.width && b.x < a.x + a.width
                    && a.y < b.y + b.height && b.y < a.y + a.height
            }
        }
        XCTAssertTrue(overlapping, "a forced stack that does not overlap is not a stack")
    }

    func testSpreadAndStackDifferDeterministically() {
        let canvas = NativeWidgetSize(width: 1024, height: 546)
        let kinds = NativeWidgetKind.allCases
        let spread = NativeWidgetLayout.placements(for: kinds, canvas: canvas, overlap: .spread)
        XCTAssertEqual(spread, NativeWidgetLayout.placements(for: kinds, canvas: canvas, overlap: .spread))
        XCTAssertNotEqual(spread, NativeWidgetLayout.placements(for: kinds, canvas: canvas, overlap: .stack))
    }

    private func assertSpread(_ canvas: NativeWidgetSize, line: UInt = #line) {
        let placements = NativeWidgetLayout.placements(for: NativeWidgetKind.allCases, canvas: canvas)
        XCTAssertEqual(placements.count, NativeWidgetKind.allCases.count, line: line)
        for card in placements {
            XCTAssertGreaterThanOrEqual(card.x, 0, "\(card.kind) left the canvas", line: line)
            XCTAssertGreaterThanOrEqual(card.y, 0, "\(card.kind) left the canvas", line: line)
            XCTAssertLessThanOrEqual(card.x + card.width, canvas.width + 0.001,
                                     "\(card.kind) ran off the right", line: line)
            XCTAssertLessThanOrEqual(card.y + card.height, canvas.height + 0.001,
                                     "\(card.kind) ran off the bottom", line: line)
        }
        for (index, a) in placements.enumerated() {
            for b in placements.dropFirst(index + 1) {
                let overlapsX = a.x < b.x + b.width && b.x < a.x + a.width
                let overlapsY = a.y < b.y + b.height && b.y < a.y + a.height
                XCTAssertFalse(overlapsX && overlapsY,
                               "\(a.kind) overlaps \(b.kind) on \(Int(canvas.width))x\(Int(canvas.height))",
                               line: line)
            }
        }
    }

    // MARK: - Contract round-trip

    func testDockBandsAndPolicyRoundTripThroughTheBridge() throws {
        let state = KatiKatiBridgeState(
            peer: BridgePeer(pid: 1, bundleIdentifier: "com.katikati.app", updatedAt: 1),
            dockBands: [band(CGRect(x: 0, y: 0, width: 1440, height: 72))],
            widgetLayout: WidgetLayoutPublication(
                dockClearance: DockClearance.allowUnderDock.rawValue,
                overlap: WidgetOverlap.stack.rawValue
            )
        )
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(KatiKatiBridgeState.self, from: data)
        XCTAssertEqual(decoded.dockBands, state.dockBands)
        XCTAssertEqual(decoded.widgetLayout.dockClearance, "allowUnderDock")
        XCTAssertEqual(decoded.widgetLayout.overlap, "stack")
    }

    func testAFileWrittenBeforeTheDockFieldsExistedStillDecodes() throws {
        // What an older KatiKati left on disk: no `dockBands`, no `widgetLayout`.
        let legacy = """
        {"schemaVersion": 1, "peer": {"pid": 7, "bundleIdentifier": "com.katikati.app", "updatedAt": 0}}
        """
        let decoded = try JSONDecoder().decode(KatiKatiBridgeState.self, from: Data(legacy.utf8))
        XCTAssertTrue(decoded.dockBands.isEmpty)
        XCTAssertEqual(decoded.widgetLayout.dockClearance, DockClearance.keepClear.rawValue)
    }

    func testUnknownValuesFallBackAndTheWarningDefaultsOn() throws {
        let suite = "wijeti.placement.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("nonsense", forKey: WidgetPlacementPreferences.overlapKey)
        let loaded = WidgetPlacementPreferences.load(defaults: defaults)
        XCTAssertEqual(loaded.overlap, .spread, "an unknown overlap value spreads rather than stacks")
        XCTAssertTrue(loaded.warnOnOverlap, "an unset warning key means warn")
        XCTAssertFalse(loaded.autoArrange, "automatic arrangement is opt-in")

        var preferences = WidgetPlacementPreferences()
        preferences.overlap = .stack
        preferences.warnOnOverlap = false
        preferences.autoArrange = true
        preferences.save(defaults: defaults)
        XCTAssertEqual(WidgetPlacementPreferences.load(defaults: defaults), preferences)
        XCTAssertTrue(WidgetPlacementPreferences.load(defaults: defaults).autoArrange)
    }

    // MARK: - Depth clock band

    func testClockExclusionTracksThePaintedClock() {
        let canvas = NativeWidgetSize(width: 1440, height: 900)
        let style = DepthClockStyle(fontSizeVw: 24, offsetYPercent: -8)
        let band = style.clockExclusion(in: canvas)
        let font = 1440 * 24.0 / 100
        XCTAssertEqual(band.width, font * 3.6, accuracy: 0.001)
        XCTAssertEqual(band.x, (1440 - font * 3.6) / 2, accuracy: 0.001)
        XCTAssertEqual(band.y, 900 * 0.14 - 900 * 0.08 - 8, accuracy: 0.001)
        XCTAssertEqual(band.height, font * 1.25 + 16, accuracy: 0.001)

        // Clamped styles stay on the canvas even at the extremes.
        let huge = DepthClockStyle(fontSizeVw: 99, offsetYPercent: 99).clockExclusion(in: canvas)
        XCTAssertGreaterThanOrEqual(huge.x, 0)
        XCTAssertGreaterThanOrEqual(huge.y, 0)
        XCTAssertLessThanOrEqual(huge.width, canvas.width)
    }

    func testCardsNeverCoverTheDepthClock() {
        let canvas = NativeWidgetSize(width: 1440, height: 826)
        let clock = DepthClockStyle(fontSizeVw: 12, offsetYPercent: 0).clockExclusion(in: canvas)
        let placements = NativeWidgetLayout.placements(
            for: NativeWidgetKind.allCases, canvas: canvas, avoiding: clock
        )
        XCTAssertEqual(placements.count, NativeWidgetKind.allCases.count)
        for card in placements {
            XCTAssertFalse(clock.intersects(card), "\(card.kind) covers the Depth clock")
            XCTAssertGreaterThanOrEqual(card.x, 0)
            XCTAssertGreaterThanOrEqual(card.y, 0)
            XCTAssertLessThanOrEqual(card.x + card.width, canvas.width + 0.001)
            XCTAssertLessThanOrEqual(card.y + card.height, canvas.height + 0.001)
        }
        for (index, a) in placements.enumerated() {
            for b in placements.dropFirst(index + 1) {
                let overlapsX = a.x < b.x + b.width && b.x < a.x + a.width
                let overlapsY = a.y < b.y + b.height && b.y < a.y + a.height
                XCTAssertFalse(overlapsX && overlapsY, "\(a.kind) overlaps \(b.kind)")
            }
        }
        XCTAssertEqual(placements, NativeWidgetLayout.placements(
            for: NativeWidgetKind.allCases, canvas: canvas, avoiding: clock
        ), "the clock-aware layout stays deterministic")
    }

    func testClockMovesCardsBelowItInsteadOfLeavingThemOnIt() {
        let canvas = NativeWidgetSize(width: 1440, height: 826)
        let kinds: [NativeWidgetKind] = [.calendar, .weather]
        let clock = DepthClockStyle(fontSizeVw: 12, offsetYPercent: 0).clockExclusion(in: canvas)
        let avoided = NativeWidgetLayout.placements(for: kinds, canvas: canvas, avoiding: clock)
        XCTAssertTrue(avoided.allSatisfy { $0.y >= clock.maxY })

        let unconstrained = NativeWidgetLayout.placements(for: kinds, canvas: canvas)
        XCTAssertLessThan(unconstrained[0].y, clock.maxY,
                          "without the clock band the cards start at the top margin")

        let stacked = NativeWidgetLayout.placements(for: kinds, canvas: canvas, overlap: .stack, avoiding: clock)
        XCTAssertTrue(stacked.allSatisfy { $0.y >= clock.maxY })
    }

    func testAnAbsentOrOffCanvasClockLeavesTheLayoutAlone() {
        let canvas = NativeWidgetSize(width: 1440, height: 900)
        let kinds: [NativeWidgetKind] = [.nowPlaying, .battery]
        let plain = NativeWidgetLayout.placements(for: kinds, canvas: canvas)
        XCTAssertEqual(plain, NativeWidgetLayout.placements(for: kinds, canvas: canvas, avoiding: nil))
        let offCanvas = NativeWidgetExclusion(x: -400, y: 0, width: 100, height: 100)
        XCTAssertEqual(plain, NativeWidgetLayout.placements(for: kinds, canvas: canvas, avoiding: offCanvas))
    }
}
