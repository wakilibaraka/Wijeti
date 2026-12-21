import XCTest
@testable import WijetiCore

/// The lock half of a scene: the card styles it carries, how a preset round-trips them, and the
/// reveal values the desktop and the preview both read.
final class LockScreenThemeFacetTests: XCTestCase {
    private func decodeFacet(_ json: String) throws -> LockScreenThemeFacet {
        try JSONDecoder().decode(LockScreenThemeFacet.self, from: Data(json.utf8))
    }

    // MARK: - Facet

    func testFacetDefaultsWhenKeysAreMissing() throws {
        let facet = try decodeFacet("{}")
        XCTAssertEqual(facet.widgets, LockScreenWidget.defaultCards)
        XCTAssertEqual(facet.cardStyle, .frosted)
        XCTAssertTrue(facet.cardStyles.isEmpty)
        // A missing key never swaps the desktop picture on its own; this agrees with
        // LockScreenSettings' own default (see LockScreenSettingsTests).
        XCTAssertFalse(facet.matchesSystemWallpaper)
        XCTAssertNil(facet.archetype)
    }

    /// An empty list is a decision (every card off), not a missing key.
    func testEmptyWidgetListStaysEmpty() throws {
        let facet = try decodeFacet(#"{"widgets":[]}"#)
        XCTAssertTrue(facet.widgets.isEmpty)
    }

    func testFacetAndSettingsAgreeOnConservativeDefault() {
        XCTAssertFalse(LockScreenThemeFacet().matchesSystemWallpaper)
        XCTAssertFalse(LockScreenThemeFacet(
            widgets: [.calendar], layout: LockScreenLayout(), cardStyle: .frosted
        ).matchesSystemWallpaper)
    }

    func testUnknownStyleNamesAreDroppedNotDefaulted() throws {
        let facet = try decodeFacet(#"""
        {"cardStyle":"venetian","cardStyles":{"music":"obsidian","weather":"glass","retired":"frosted"}}
        """#)
        XCTAssertEqual(facet.cardStyle, .frosted)
        XCTAssertEqual(facet.cardStyles, ["music": .obsidian])
        XCTAssertEqual(facet.style(for: .music), .obsidian)
        // No override: the stack's style, not a silent .frosted.
        XCTAssertEqual(facet.style(for: .calendar), .frosted)
    }

    func testSavedOrderAndDuplicatesAreNormalised() throws {
        let facet = try decodeFacet(#"{"widgets":["music","retired","calendar","music"]}"#)
        XCTAssertEqual(facet.widgets, [.music, .calendar])
    }

    func testLayoutIsClampedOnDecode() throws {
        let facet = try decodeFacet(#"{"layout":{"anchorX":4,"anchorY":-2,"scale":9,"spacing":0}}"#)
        XCTAssertEqual(facet.layout.anchorX, LockScreenLayout.Limits.anchorX.upperBound)
        XCTAssertEqual(facet.layout.anchorY, LockScreenLayout.Limits.anchorY.lowerBound)
        XCTAssertEqual(facet.layout.scale, LockScreenLayout.Limits.scale.upperBound)
        XCTAssertEqual(facet.layout.spacing, LockScreenLayout.Limits.spacing.lowerBound)
    }

    func testFacetRoundTrips() throws {
        let facet = LockScreenThemeFacet(
            widgets: [.weather, .music],
            layout: LockScreenLayout(anchorX: 0.2, anchorY: 0.5, stacksVertically: true),
            cardStyle: .borderless,
            cardStyles: ["music": .obsidian],
            matchesSystemWallpaper: false,
            archetype: .alpineDepth
        )
        let decoded = try JSONDecoder().decode(
            LockScreenThemeFacet.self,
            from: try JSONEncoder().encode(facet)
        )
        XCTAssertEqual(decoded, facet)
    }

    // MARK: - Presets

    func testArchetypePresetsCarryTheirFacet() throws {
        for archetype in LockSceneArchetype.allCases {
            let preset = try XCTUnwrap(
                WholeMacScenePreset.builtIn.first { $0.id == archetype.rawValue },
                "\(archetype.rawValue) has no built-in preset"
            )
            let facet = try XCTUnwrap(preset.lock, "\(archetype.rawValue) has no lock facet")
            XCTAssertEqual(facet.archetype, archetype)
            XCTAssertFalse(facet.widgets.isEmpty)
            // Built-in archetypes opt in explicitly; the facet default itself is false.
            XCTAssertTrue(facet.matchesSystemWallpaper)
        }
    }

    /// The Alpine reference is a borderless rail: the facet has to say so, or the preset is only
    /// half of the look.
    func testAlpinePresetIsABorderlessLeftRail() throws {
        let preset = try XCTUnwrap(
            WholeMacScenePreset.builtIn.first { $0.id == LockSceneArchetype.alpineDepth.rawValue }
        )
        let facet = try XCTUnwrap(preset.lock)
        XCTAssertEqual(facet.cardStyle, .borderless)
        XCTAssertTrue(facet.layout.stacksVertically)
        XCTAssertLessThan(facet.layout.anchorX, 0.5)
    }

    /// Older presets have no `lock` key and must keep loading; the web export must not change shape.
    func testPresetWithoutFacetDecodesAndExportIsUnchanged() throws {
        let preset = try WholeMacScenePreset.decodeFlexible(
            from: Data(#"{"id":"legacy","name":"Legacy","packId":"fuji-express-depth"}"#.utf8)
        )
        XCTAssertNil(preset.lock)
        let exported = try JSONSerialization.jsonObject(with: preset.exportWebCompatibleJSON())
        let dict = try XCTUnwrap(exported as? [String: Any])
        XCTAssertNil(dict["lock"])
        XCTAssertEqual(dict["id"] as? String, "legacy")
    }

    func testDecodeFlexibleReadsTheFacetAndSurvivesABrokenOne() throws {
        let good = try WholeMacScenePreset.decodeFlexible(from: Data(#"""
        {"id":"a","name":"A","packId":"fuji-express-depth",
         "lock":{"cardStyle":"obsidian","widgets":["music"]}}
        """#.utf8))
        XCTAssertEqual(good.lock?.cardStyle, .obsidian)
        XCTAssertEqual(good.lock?.widgets, [.music])

        // A facet that is not an object must not cost the desktop half of the preset.
        let broken = try WholeMacScenePreset.decodeFlexible(from: Data(#"""
        {"id":"b","name":"B","packId":"window-horizon-depth","lock":"nonsense"}
        """#.utf8))
        XCTAssertNil(broken.lock)
        XCTAssertEqual(broken.packId, "window-horizon-depth")
    }

    // MARK: - Choreography

    func testStagesStartWhereTheyShouldAndLandOnTheirEndValues() {
        let reveal = LockToDesktopChoreography.standard
        for stage in reveal.stages {
            XCTAssertEqual(stage.value(at: 0, total: reveal.totalDuration),
                           stage.from, accuracy: 0.0001)
            XCTAssertEqual(stage.value(at: reveal.totalDuration, total: reveal.totalDuration),
                           stage.to, accuracy: 0.0001)
        }
    }

    func testBlurResolvesAndDockLands() {
        let reveal = LockToDesktopChoreography.standard
        XCTAssertEqual(reveal.blur.value(at: 0, total: reveal.totalDuration), 28, accuracy: 0.0001)
        XCTAssertEqual(reveal.blur.value(at: reveal.totalDuration, total: reveal.totalDuration),
                       0, accuracy: 0.0001)
        XCTAssertEqual(reveal.musicDock.value(at: 0, total: reveal.totalDuration), 1, accuracy: 0.0001)
        XCTAssertEqual(reveal.musicDock.value(at: reveal.totalDuration, total: reveal.totalDuration),
                       0, accuracy: 0.0001)
    }

    /// Every stage is monotonic in the direction it travels: a value that overshoots and comes back
    /// would read as a bounce nobody asked for.
    func testStagesMoveMonotonically() {
        let reveal = LockToDesktopChoreography.standard
        var elapsed = 0.0
        var previous = reveal.stages.map { $0.value(at: 0, total: reveal.totalDuration) }
        while elapsed < reveal.totalDuration {
            elapsed += 0.01
            let current = reveal.stages.map { $0.value(at: elapsed, total: reveal.totalDuration) }
            for (index, stage) in reveal.stages.enumerated() {
                let delta = current[index] - previous[index]
                if stage.to >= stage.from {
                    XCTAssertGreaterThanOrEqual(delta, -0.0001)
                } else {
                    XCTAssertLessThanOrEqual(delta, 0.0001)
                }
            }
            previous = current
        }
    }

    func testRevealReportsFinishedOnlyAtTheEnd() {
        let reveal = LockToDesktopChoreography.standard
        XCTAssertFalse(reveal.isFinished(at: reveal.totalDuration - 0.01))
        XCTAssertTrue(reveal.isFinished(at: reveal.totalDuration))
    }

    func testZeroDurationDoesNotDivideByZero() {
        let stage = LockToDesktopChoreography.Stage(begin: 0, duration: 0, from: 0, to: 1)
        XCTAssertEqual(stage.value(at: 0, total: 0), 1, accuracy: 0.0001)
    }
}
