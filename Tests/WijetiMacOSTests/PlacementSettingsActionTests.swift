import XCTest

@testable import WijetiCore
@testable import WijetiMacOS

/// Drives the desktop-placement switch the way the picker does — through
/// `PreferencesModel.setOverlapPolicy` and `setWarnOnOverlap` — and proves the three things the
/// user-visible promise depends on: the choice is persisted, the warning is said exactly once, and
/// the very next layout pass lays out in the same, whole work area.
///
/// A dock band is published here too: it is reported for the warning *and* reserved by the safe
/// area. The earlier attempt failed because reserving it also scaled the whole layout; the solver
/// now keeps card sizes and packs them into the remaining rectangle.
///
/// Everything runs against a scratch `UserDefaults` suite and a captured toast sink, so no real
/// preference, widget directory or desktop is touched.
@MainActor
final class PlacementSettingsActionTests: XCTestCase {
    /// `visibleFrame` of a 1440x900 display without a menu bar.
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

    /// The work area the app now uses: the safe area, which reserves the KatiKati band and a
    /// 20 pt margin. Cards are packed inside it and never scaled to fit.
    private func workArea() -> CGRect {
        DesktopSafeArea.area(visible: visible, dockBands: [band])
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

    // MARK: - The default the user starts from

    func testDefaultsKeepTheWholeDesktopSpreadAndWarn() {
        let persisted = WidgetPlacementPreferences.load(defaults: defaults)
        XCTAssertEqual(persisted.overlap, .spread)
        XCTAssertTrue(persisted.warnOnOverlap, "an unexpected overlap is worth mentioning by default")

        let area = workArea()
        let cards = laidOut(persisted.overlap, in: area)
        let overlaps = overlapPairs(cards)
        let inside = insideCount(cards, in: area)

        print("wijeti action: defaults persisted=\(persisted.overlap.rawValue) warn=\(persisted.warnOnOverlap) "
            + "toasts=\(toasts.lines.count) work=\(describe(area)) overlaps=\(overlaps) "
            + "inside=\(inside)/\(cards.count) dockCovered=\(dockCoveredCount(cards, in: area))")

        XCTAssertEqual(area.minY, visible.minY + dockHeight + 20,
                       "the published band is reserved, plus the 20 pt margin")
        XCTAssertEqual(area.minX, visible.minX + 20)
        XCTAssertEqual(overlaps, 0, "the default layout does not stack cards")
        XCTAssertEqual(inside, cards.count)
    }

    /// The band is still counted for the warning, and is now also reserved for placement.
    func testPublishedDockBandIsReportedAndReserved() {
        let area = workArea()
        XCTAssertGreaterThan(
            WidgetWorkArea.coveredHeight(
                of: CGRect(x: 400, y: 10, width: 200, height: 120),
                bands: [band], screen: screen
            ),
            0,
            "a card in the band is what the toast quotes"
        )
        XCTAssertGreaterThan(area.minY, visible.minY, "the safe area clears the dock")
    }

    // MARK: - Stacking through the real switch

    func testAllowStackingPersistsWarnsOnceAndOverlapsInsideTheWorkArea() {
        let area = workArea()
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
        let area = workArea()
        let cards = laidOut(persisted.overlap, in: area)
        print("wijeti action: setOverlapPolicy(.spread) persisted=\(persisted.overlap.rawValue) "
            + "toasts=\(toasts.lines.count) overlaps=\(overlapPairs(cards)) "
            + "inside=\(insideCount(cards, in: area))/\(cards.count)")

        XCTAssertEqual(persisted.overlap, .spread)
        XCTAssertEqual(toasts.lines.count, 1)
        XCTAssertEqual(overlapPairs(cards), 0)
    }

    // MARK: - The warning switch, and a restart

    func testWarningCanBeTurnedOffAndStaysOffAcrossAReload() {
        model.setWarnOnOverlap(false)
        XCTAssertFalse(WidgetPlacementPreferences.load(defaults: defaults).warnOnOverlap)

        let relaunched = PreferencesModel(
            host: Self.makeHost(scratch: scratch),
            defaults: defaults.relaunched(),
            warn: { _ in XCTFail("a reload must not warn") }
        )
        XCTAssertFalse(relaunched.warnOnOverlap)
        XCTAssertEqual(toasts.lines.count, 0, "turning the warning off does not announce itself")
    }

    func testStackingIsStableAcrossAReload() throws {
        model.setOverlapPolicy(.stack)
        XCTAssertEqual(toasts.lines.count, 1, "one warning per switch-on")

        // A restart reads the persisted values from a brand-new defaults object.
        let relaunchedDefaults = defaults.relaunched()
        let relaunched = PreferencesModel(
            host: Self.makeHost(scratch: scratch),
            defaults: relaunchedDefaults,
            warn: { _ in XCTFail("a reload must not re-warn") }
        )

        XCTAssertEqual(relaunched.overlapPolicy, .stack)

        let persisted = WidgetPlacementPreferences.load(defaults: relaunchedDefaults)
        let area = workArea()
        let cards = laidOut(persisted.overlap, in: area)
        let overlaps = overlapPairs(cards)
        let inside = insideCount(cards, in: area)

        print("wijeti action: reload persisted=\(persisted.overlap.rawValue) "
            + "toasts=\(toasts.lines.count) work=\(describe(area)) overlaps=\(overlaps) "
            + "inside=\(inside)/\(cards.count) dockCovered=\(dockCoveredCount(cards, in: area))")

        XCTAssertEqual(persisted.overlap, .stack)
        XCTAssertEqual(area.minY, visible.minY + dockHeight + 20)
        XCTAssertGreaterThan(overlaps, 0)
        XCTAssertEqual(inside, cards.count)
    }

    // MARK: - The warning copy

    func testWarningNamesTheDockAndOffersAutoArrange() {
        let copy = ScreenCoordinator.overlapWarning(
            pairs: 0,
            example: "",
            underDock: ["foreground", "background"]
        )
        print("wijeti action: warning copy=\"\(copy)\"")
        XCTAssertTrue(copy.contains("may sit under the dock"))
        XCTAssertTrue(copy.contains("2 widgets"))
        XCTAssertTrue(copy.contains("Auto-Arrange"), "the copy names the action that corrects it")
    }

    func testArrangeToastNamesCardsThatCannotFit() {
        let one = ScreenCoordinator.arrangeToastMessage(
            changed: true,
            unresolved: ["calendar"],
            names: ["calendar": "Liquid Glass Calendar"]
        )
        XCTAssertEqual(
            one,
            "Widgets arranged. 1 widget could not fit cleanly (Liquid Glass Calendar)."
        )
        let two = ScreenCoordinator.arrangeToastMessage(
            changed: true,
            unresolved: ["weather", "photo"],
            names: ["weather": "Weather", "photo": "Photo Frame"]
        )
        XCTAssertEqual(
            two,
            "Widgets arranged. 2 widgets could not fit cleanly (Weather, Photo Frame)."
        )
    }
}
