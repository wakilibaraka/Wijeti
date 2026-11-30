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

    func testBottomDockBandIsTrimmedWithTheClearanceGap() {
        // The system Dock has already taken 74 pt of `visibleFrame`; Dock II adds its own 72 pt.
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 826)
        let area = WidgetWorkArea.area(
            screen: screen, visible: visible,
            bands: [band(CGRect(x: 0, y: 0, width: 1440, height: 72))],
            clearance: .keepClear
        )
        XCTAssertEqual(area.minY, 80, accuracy: 0.001, "dock height plus the 8 pt gap")
        XCTAssertEqual(area.height, 746, accuracy: 0.001)
        XCTAssertEqual(area.width, 1440, accuracy: 0.001)
    }

    func testLeftDockBandIsTrimmed() {
        let area = WidgetWorkArea.area(
            screen: screen, visible: screen,
            bands: [band(CGRect(x: 0, y: 0, width: 60, height: 900))],
            clearance: .keepClear
        )
        XCTAssertEqual(area.minX, 68, accuracy: 0.001)
        XCTAssertEqual(area.width, 1372, accuracy: 0.001)
        XCTAssertEqual(area.height, 900, accuracy: 0.001)
    }

    func testRightDockBandIsTrimmed() {
        let area = WidgetWorkArea.area(
            screen: screen, visible: screen,
            bands: [band(CGRect(x: 1380, y: 0, width: 60, height: 900))],
            clearance: .keepClear
        )
        XCTAssertEqual(area.maxX, 1372, accuracy: 0.001)
        XCTAssertEqual(area.width, 1372, accuracy: 0.001)
    }

    func testAutoHidingDockReservesNothing() {
        let area = WidgetWorkArea.area(
            screen: screen, visible: screen,
            bands: [band(CGRect(x: 0, y: 0, width: 1440, height: 72), autoHide: true)],
            clearance: .keepClear
        )
        XCTAssertEqual(area, screen, "a hidden dock is not on screen, so it reserves no desktop")
    }

    func testForcedClearanceKeepsTheWholeWorkArea() {
        let area = WidgetWorkArea.area(
            screen: screen, visible: screen,
            bands: [band(CGRect(x: 0, y: 0, width: 1440, height: 72))],
            clearance: .allowUnderDock
        )
        XCTAssertEqual(area, screen)
    }

    func testBandOnAnotherDisplayReservesNothing() {
        let area = WidgetWorkArea.area(
            screen: screen, visible: screen,
            bands: [band(CGRect(x: 2000, y: 0, width: 1440, height: 72), uuid: "display-2")],
            clearance: .keepClear
        )
        XCTAssertEqual(area, screen)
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

    func testUnknownPolicyFallsBackToKeepClear() throws {
        let suite = "wijeti.placement.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("nonsense", forKey: WidgetPlacementPreferences.dockClearanceKey)
        XCTAssertEqual(WidgetPlacementPreferences.load(defaults: defaults).dockClearance, .keepClear)

        var preferences = WidgetPlacementPreferences()
        preferences.dockClearance = .allowUnderDock
        preferences.overlap = .stack
        preferences.save(defaults: defaults)
        XCTAssertEqual(WidgetPlacementPreferences.load(defaults: defaults), preferences)
    }
}
