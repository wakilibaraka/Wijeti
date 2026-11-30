import XCTest

@testable import WijetiCore
@testable import WijetiMacOS

/// Drives the two switches in Settings › Widgets the way the pickers do — through
/// `PreferencesModel.setDockClearance` / `setOverlapPolicy` — and proves the three things the
/// user-visible promise depends on: the choice is persisted, the warning is said exactly once,
/// and the very next layout pass lays out in the new work area.
///
/// Everything runs against a scratch `UserDefaults` suite and a captured toast sink, so no real
/// preference, widget directory or desktop is touched.
@MainActor
final class PlacementSettingsActionTests: XCTestCase {
    /// `visibleFrame` of a 1440x900 display without a menu bar, so the only thing that can move
    /// the work area is KatiKati's band.
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private var visible: CGRect { screen }
    private let dockHeight = 74.0

    private var band: DockBand {
        DockBand(
            displayUUID: "livecheck-display",
            rect: BridgeRect(x: 0, y: 0, width: screen.width, height: dockHeight),
            edge: "bottom",
            updatedAt: 1
        )
    }

    private var defaults: ScratchDefaults!
    private var host: HostApp!
    private var model: PreferencesModel!
    private let toasts = ToastSink()
    private var scratch: URL!

    /// The toast sink the model is built with. A class so the closure can append to it.
    private final class ToastSink {
        var lines: [String] = []
    }

    /// A scratch `UserDefaults` that keeps its values in memory.
    ///
    /// It is a real `UserDefaults`, so production's `save(defaults:)`/`load(defaults:)` calls run
    /// exactly as they do against `.standard`, but a suite-backed one would leave its plist husk in
    /// the user's Preferences folder, and a test run must not mark the machine it runs on.
    final class ScratchDefaults: UserDefaults {
        private var storage: [String: Any] = [:]

        /// What a relaunch gets: a brand-new defaults object holding the values written so far.
        func relaunched() -> ScratchDefaults {
            let copy = ScratchDefaults()
            copy.storage = storage
            return copy
        }

        override func object(forKey defaultName: String) -> Any? { storage[defaultName] }
        override func set(_ value: Any?, forKey defaultName: String) { storage[defaultName] = value }
        override func removeObject(forKey defaultName: String) { storage.removeValue(forKey: defaultName) }
        override func string(forKey defaultName: String) -> String? { storage[defaultName] as? String }
        override func bool(forKey defaultName: String) -> Bool { storage[defaultName] as? Bool ?? false }
        override func dictionaryRepresentation() -> [String: Any] { storage }
    }

    override func setUpWithError() throws {
        defaults = ScratchDefaults()
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-placement-actions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        toasts.lines = []
        host = Self.makeHost(scratch: scratch)
        model = PreferencesModel(host: host, defaults: defaults, warn: { [toasts] message in
            toasts.lines.append(message)
        })
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private static func makeHost(scratch: URL) -> HostApp {
        let platform = AppKitPlatform(serverResources: scratch)
        return HostApp(
            platform: platform,
            widgetDirectory: scratch.appendingPathComponent("widgets", isDirectory: true),
            settingsDirectory: scratch.appendingPathComponent("settings", isDirectory: true),
            port: nil,
            loginShell: false,
            pollInterval: 3600
        )
    }

    // MARK: - Recomputed layout

    private func workArea(_ policy: DockClearance, bands: [DockBand]? = nil) -> CGRect {
        WidgetWorkArea.area(
            screen: screen,
            visible: visible,
            bands: bands ?? [band],
            clearance: policy
        )
    }

    private func laidOut(_ overlap: WidgetOverlap, in area: CGRect) -> [NativeWidgetPlacement] {
        NativeWidgetLayout.placements(
            for: NativeWidgetKind.allCases,
            canvas: NativeWidgetSize(width: area.width, height: area.height),
            overlap: overlap
        )
    }

    private func overlapPairs(_ cards: [NativeWidgetPlacement]) -> Int {
        var pairs = 0
        for (index, a) in cards.enumerated() {
            for b in cards.dropFirst(index + 1) where a.x < b.x + b.width && b.x < a.x + a.width
                && a.y < b.y + b.height && b.y < a.y + a.height {
                pairs += 1
            }
        }
        return pairs
    }

    private func insideCount(_ cards: [NativeWidgetPlacement], in area: CGRect) -> Int {
        cards.filter {
            $0.x >= 0 && $0.y >= 0
                && $0.x + $0.width <= area.width + 0.5
                && $0.y + $0.height <= area.height + 0.5
        }.count
    }

    private func dockCoveredCount(_ cards: [NativeWidgetPlacement], in area: CGRect) -> Int {
        cards.filter { card in
            let cocoa = BridgeRect(
                x: area.minX + card.x,
                y: area.maxY - card.y - card.height,
                width: card.width,
                height: card.height
            )
            return WidgetPlacementRules.isCovered(cocoa, by: [band], on: BridgeRect(screen))
        }.count
    }

    private func describe(_ area: CGRect) -> String {
        "\(Int(area.width))x\(Int(area.height))"
    }

    // MARK: - Keep clear + spread (the default the user starts from)

    func testDefaultsAreKeepClearAndSpreadAndLeaveNoOverlap() {
        let persisted = WidgetPlacementPreferences.load(defaults: defaults)
        XCTAssertEqual(persisted.dockClearance, .keepClear)
        XCTAssertEqual(persisted.overlap, .spread)

        let area = workArea(persisted.dockClearance)
        let cards = laidOut(persisted.overlap, in: area)
        let overlaps = overlapPairs(cards)
        let inside = insideCount(cards, in: area)
        let covered = dockCoveredCount(cards, in: area)

        print("wijeti action: defaults persisted=\(persisted.dockClearance.rawValue)/\(persisted.overlap.rawValue) "
            + "toasts=\(toasts.lines.count) work=\(describe(area)) overlaps=\(overlaps) "
            + "inside=\(inside)/\(cards.count) dockCovered=\(covered)")

        XCTAssertEqual(area.height, screen.height - dockHeight - WidgetPlacementRules.defaultGap, accuracy: 0.001)
        XCTAssertEqual(overlaps, 0)
        XCTAssertEqual(inside, cards.count)
        XCTAssertEqual(covered, 0)
        XCTAssertTrue(toasts.lines.isEmpty)
    }

    // MARK: - Forced dock clearance through the real switch

    func testAllowUnderDockPersistsWarnsOnceAndUntrimsTheWorkArea() {
        let before = workArea(model.dockClearance)
        let beforeCards = laidOut(model.overlapPolicy, in: before)
        let beforeCovered = dockCoveredCount(beforeCards, in: before)

        model.setDockClearance(.allowUnderDock)

        let persisted = WidgetPlacementPreferences.load(defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: WidgetPlacementPreferences.dockClearanceKey), "allowUnderDock")
        XCTAssertEqual(persisted.dockClearance, .allowUnderDock)

        XCTAssertEqual(toasts.lines.count, 1, "one switch-on, one warning")
        let copy = try? XCTUnwrap(toasts.lines.first)
        XCTAssertEqual(copy?.contains("sit under the KatiKati dock"), true)

        // The next pass reads the preference fresh, exactly like `ScreenCoordinator` does.
        let after = workArea(persisted.dockClearance)
        let afterCards = laidOut(persisted.overlap, in: after)
        let afterOverlaps = overlapPairs(afterCards)
        let afterInside = insideCount(afterCards, in: after)
        let afterCovered = dockCoveredCount(afterCards, in: after)

        print("wijeti action: setDockClearance(.allowUnderDock) persisted=\(persisted.dockClearance.rawValue) "
            + "toasts=\(toasts.lines.count) copy=\"\(toasts.lines.first ?? "")\" "
            + "workBefore=\(describe(before)) workAfter=\(describe(after)) dockCoveredBefore=\(beforeCovered) "
            + "dockCoveredAfter=\(afterCovered) overlaps=\(afterOverlaps) inside=\(afterInside)/\(afterCards.count)")

        XCTAssertEqual(after, screen, "the forced mode must not trim the dock band")
        XCTAssertGreaterThan(afterCovered, beforeCovered, "cards reach the dock only once it is allowed")
        XCTAssertEqual(afterInside, afterCards.count)
        XCTAssertEqual(afterOverlaps, 0, "forcing the dock does not force overlap")
        XCTAssertEqual(model.status, "Widgets may now sit behind the KatiKati dock.")
    }

    func testSwitchingTheSameValueBackOnIsSilent() {
        model.setDockClearance(.allowUnderDock)
        XCTAssertEqual(toasts.lines.count, 1)
        model.setDockClearance(.allowUnderDock)   // the picker re-sends the current value
        XCTAssertEqual(toasts.lines.count, 1, "re-selecting the active mode must not warn again")
    }

    func testKeepClearBackOnTrimsAndSaysNothing() {
        model.setDockClearance(.allowUnderDock)
        model.setDockClearance(.keepClear)

        let persisted = WidgetPlacementPreferences.load(defaults: defaults)
        let area = workArea(persisted.dockClearance)
        let cards = laidOut(persisted.overlap, in: area)
        print("wijeti action: setDockClearance(.keepClear) persisted=\(persisted.dockClearance.rawValue) "
            + "toasts=\(toasts.lines.count) work=\(describe(area)) overlaps=\(overlapPairs(cards)) "
            + "inside=\(insideCount(cards, in: area))/\(cards.count)")

        XCTAssertEqual(persisted.dockClearance, .keepClear)
        XCTAssertEqual(toasts.lines.count, 1, "only the switch-on warns")
        XCTAssertEqual(area.height, screen.height - dockHeight - WidgetPlacementRules.defaultGap, accuracy: 0.001)
        XCTAssertEqual(overlapPairs(cards), 0)
    }

    // MARK: - Forced overlap through the real switch

    func testAllowStackingPersistsWarnsOnceAndOverlapsInsideTheWorkArea() {
        let area = workArea(model.dockClearance)
        let spread = laidOut(model.overlapPolicy, in: area)
        XCTAssertEqual(overlapPairs(spread), 0)

        model.setOverlapPolicy(.stack)

        let persisted = WidgetPlacementPreferences.load(defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: WidgetPlacementPreferences.overlapKey), "stack")
        XCTAssertEqual(persisted.overlap, .stack)
        XCTAssertEqual(toasts.lines.count, 1)
        XCTAssertEqual(toasts.lines.first?.contains("stack on top of each other"), true)

        let stacked = laidOut(persisted.overlap, in: area)
        let overlaps = overlapPairs(stacked)
        let inside = insideCount(stacked, in: area)

        print("wijeti action: setOverlapPolicy(.stack) persisted=\(persisted.overlap.rawValue) "
            + "toasts=\(toasts.lines.count) copy=\"\(toasts.lines.first ?? "")\" "
            + "work=\(describe(area)) overlaps=\(overlaps) inside=\(inside)/\(stacked.count) "
            + "spreadOverlaps=\(overlapPairs(spread))")

        XCTAssertGreaterThan(overlaps, 0, "a stack that does not overlap is not a stack")
        XCTAssertEqual(inside, stacked.count, "stacking still stays inside the work area")
        XCTAssertEqual(model.status, "Widgets may now overlap each other.")
    }

    func testSpreadBackOnSeparatesAgain() {
        model.setOverlapPolicy(.stack)
        model.setOverlapPolicy(.spread)

        let persisted = WidgetPlacementPreferences.load(defaults: defaults)
        let area = workArea(persisted.dockClearance)
        let cards = laidOut(persisted.overlap, in: area)
        print("wijeti action: setOverlapPolicy(.spread) persisted=\(persisted.overlap.rawValue) "
            + "toasts=\(toasts.lines.count) overlaps=\(overlapPairs(cards)) "
            + "inside=\(insideCount(cards, in: area))/\(cards.count)")

        XCTAssertEqual(persisted.overlap, .spread)
        XCTAssertEqual(toasts.lines.count, 1)
        XCTAssertEqual(overlapPairs(cards), 0)
    }

    // MARK: - Both forced at once, and after a restart

    func testBothForcedModesAreStableAcrossAReload() throws {
        model.setDockClearance(.allowUnderDock)
        model.setOverlapPolicy(.stack)
        XCTAssertEqual(toasts.lines.count, 2, "one warning per switch-on")

        // A restart reads the persisted values from a brand-new defaults object.
        let relaunchedDefaults = defaults.relaunched()
        let relaunched = PreferencesModel(
            host: Self.makeHost(scratch: scratch),
            defaults: relaunchedDefaults,
            warn: { _ in XCTFail("a reload must not re-warn") }
        )

        XCTAssertEqual(relaunched.dockClearance, .allowUnderDock)
        XCTAssertEqual(relaunched.overlapPolicy, .stack)

        let persisted = WidgetPlacementPreferences.load(defaults: relaunchedDefaults)
        let area = workArea(persisted.dockClearance)
        let cards = laidOut(persisted.overlap, in: area)
        let overlaps = overlapPairs(cards)
        let inside = insideCount(cards, in: area)

        print("wijeti action: reload persisted=\(persisted.dockClearance.rawValue)/\(persisted.overlap.rawValue) "
            + "toasts=\(toasts.lines.count) work=\(describe(area)) overlaps=\(overlaps) "
            + "inside=\(inside)/\(cards.count) dockCovered=\(dockCoveredCount(cards, in: area))")

        XCTAssertEqual(persisted.dockClearance, .allowUnderDock)
        XCTAssertEqual(persisted.overlap, .stack)
        XCTAssertEqual(area, screen)
        XCTAssertGreaterThan(overlaps, 0)
        XCTAssertEqual(inside, cards.count)
    }
}
