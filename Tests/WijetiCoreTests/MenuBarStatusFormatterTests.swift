import XCTest
@testable import WijetiCore

final class MenuBarStatusFormatterTests: XCTestCase {
    private func scratchDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "com.wijeti.tests.menubar.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    // MARK: Preferences

    func testDefaultsArePhasePulseWithNoCalmAndTheBuiltInScene() {
        let prefs = MenuBarPreferences.load(defaults: scratchDefaults())
        XCTAssertEqual(prefs.mode, .phasePulse)
        XCTAssertFalse(prefs.calmDesktop)
        // Interaction is opt-in: an unset key must keep the desktop clickable through widgets.
        XCTAssertFalse(prefs.interactiveWidgets)
        XCTAssertEqual(prefs.activeScenePresetID, MenuBarPreferences.defaultScenePresetID)
    }

    func testPreferencesRoundTrip() {
        let defaults = scratchDefaults()
        let saved = MenuBarPreferences(
            mode: .weatherGlance,
            calmDesktop: true,
            activeScenePresetID: "midnight-focus",
            interactiveWidgets: true
        )
        saved.save(defaults: defaults)
        XCTAssertEqual(MenuBarPreferences.load(defaults: defaults), saved)
    }

    func testAnUnknownPersistedModeFallsBackToTheDefault() {
        let defaults = scratchDefaults()
        defaults.set("someFutureMode", forKey: MenuBarPreferences.modeKey)
        XCTAssertEqual(MenuBarPreferences.load(defaults: defaults).mode, .phasePulse)
    }

    func testDisplayModesCycleAndWrap() {
        XCTAssertEqual(MenuBarDisplayMode.phasePulse.next, .weatherGlance)
        XCTAssertEqual(MenuBarDisplayMode.weatherGlance.next, .nowPlaying)
        XCTAssertEqual(MenuBarDisplayMode.nowPlaying.next, .minimal)
        XCTAssertEqual(MenuBarDisplayMode.minimal.next, .phasePulse)
    }

    // MARK: Dot tone

    func testDotIsSkyWhilePlaying() {
        let input = MenuBarStatusInput(engine: .depth)
        XCTAssertEqual(MenuBarStatusFormatter.dotTone(input), .playing)
    }

    func testDotIsAmberWhenAGuardPausedPlayback() {
        let input = MenuBarStatusInput(engine: .aerial, pauseReason: .hidden, coverage: 0.74)
        XCTAssertEqual(MenuBarStatusFormatter.dotTone(input), .guarded)
    }

    func testDotIsMutedWhenCalmOrManuallyPaused() {
        XCTAssertEqual(
            MenuBarStatusFormatter.dotTone(MenuBarStatusInput(engine: .aerial, isCalm: true)),
            .calm
        )
        XCTAssertEqual(
            MenuBarStatusFormatter.dotTone(MenuBarStatusInput(engine: .aerial, isPaused: true)),
            .calm
        )
        // A manual pause outranks a guard, because the user is the one holding it.
        XCTAssertEqual(
            MenuBarStatusFormatter.dotTone(
                MenuBarStatusInput(engine: .aerial, isPaused: true, pauseReason: .battery)
            ),
            .calm
        )
    }

    // MARK: Guard line

    func testGuardLineReportsPlayingWithCoverage() {
        let input = MenuBarStatusInput(engine: .aerial, coverage: 0.14)
        XCTAssertEqual(MenuBarStatusFormatter.guardLine(input), "Playing · 14% covered")
    }

    func testGuardLineNamesTheCoveringApp() {
        let input = MenuBarStatusInput(
            engine: .aerial, pauseReason: .hidden, coverage: 0.74, coveringApp: "Safari"
        )
        XCTAssertEqual(MenuBarStatusFormatter.guardLine(input), "Paused · 74% covered by Safari")
    }

    func testGuardLineFallsBackToWindowsWhenTheAppIsUnknown() {
        let input = MenuBarStatusInput(engine: .aerial, pauseReason: .hidden, coverage: 0.5)
        XCTAssertEqual(MenuBarStatusFormatter.guardLine(input), "Paused · 50% covered by windows")
    }

    func testGuardLineUsesTheGuardTitleForNonOcclusionPauses() {
        let input = MenuBarStatusInput(engine: .aerial, pauseReason: .camera)
        XCTAssertEqual(MenuBarStatusFormatter.guardLine(input), "Paused · Camera in use")
    }

    func testGuardLineSaysWhyASilentDepthSceneIsFine() {
        let input = MenuBarStatusInput(engine: .depth)
        XCTAssertEqual(MenuBarStatusFormatter.guardLine(input), "Playing · Depth scene")
    }

    func testGuardLineReportsNoEngine() {
        XCTAssertEqual(
            MenuBarStatusFormatter.guardLine(MenuBarStatusInput(engine: .none)),
            "No live wallpaper"
        )
        // A dot that claims playback while nothing is painting would be a lie.
        XCTAssertEqual(
            MenuBarStatusFormatter.dotTone(MenuBarStatusInput(engine: .none)),
            .calm
        )
    }

    func testGuardLineRespectsAManualPauseFirst() {
        let input = MenuBarStatusInput(engine: .aerial, isPaused: true)
        XCTAssertEqual(MenuBarStatusFormatter.guardLine(input), "Paused · you paused it")
    }

    // MARK: Title, temperature, truncation

    func testPhaseAndMinimalModesShowNoTitle() {
        XCTAssertNil(MenuBarStatusFormatter.title(for: MenuBarStatusInput(mode: .phasePulse, temperatureCelsius: 24)))
        XCTAssertNil(MenuBarStatusFormatter.title(for: MenuBarStatusInput(mode: .minimal, trackTitle: "Song", isTrackPlaying: true)))
    }

    func testWeatherTitleFormatsCelsiusAndFahrenheit() {
        let metric = MenuBarStatusInput(mode: .weatherGlance, temperatureCelsius: 24.4)
        XCTAssertEqual(MenuBarStatusFormatter.title(for: metric), "24°")
        let imperial = MenuBarStatusInput(mode: .weatherGlance, temperatureCelsius: 24, usesFahrenheit: true)
        XCTAssertEqual(MenuBarStatusFormatter.title(for: imperial), "75°")
    }

    func testWeatherModeFallsBackToPhaseOnlyWithoutAReading() {
        let input = MenuBarStatusInput(mode: .weatherGlance, phase: .sunset, temperatureCelsius: nil)
        XCTAssertNil(MenuBarStatusFormatter.title(for: input))
        XCTAssertEqual(
            MenuBarStatusFormatter.symbolName(for: input),
            MenuBarStatusFormatter.symbolName(for: .sunset)
        )
    }

    func testTemperatureRejectsNonFiniteReadings() {
        XCTAssertNil(MenuBarStatusFormatter.temperatureText(celsius: .nan, fahrenheit: false))
        XCTAssertNil(MenuBarStatusFormatter.temperatureText(celsius: .infinity, fahrenheit: false))
    }

    func testNowPlayingTitleOnlyWhilePlaying() {
        let playing = MenuBarStatusInput(mode: .nowPlaying, trackTitle: "Everything In Its Right Place", isTrackPlaying: true)
        XCTAssertEqual(MenuBarStatusFormatter.title(for: playing), "Everything In Its")
        let idle = MenuBarStatusInput(mode: .nowPlaying, trackTitle: "Everything In Its Right Place", isTrackPlaying: false)
        XCTAssertNil(MenuBarStatusFormatter.title(for: idle))
    }

    func testTrackTruncationBreaksAtAWordAndHardCutsWhenItMust() {
        XCTAssertEqual(MenuBarStatusFormatter.truncatedTrack("Short", limit: 18), "Short")
        XCTAssertEqual(MenuBarStatusFormatter.truncatedTrack("A Very Long Track Title", limit: 18), "A Very Long Track")
        XCTAssertEqual(MenuBarStatusFormatter.truncatedTrack("Antidisestablishmentarianism", limit: 18), "Antidisestablishme")
    }

    func testSymbolsTrackThePhase() {
        XCTAssertEqual(MenuBarStatusFormatter.symbolName(for: .sunrise), "sunrise.fill")
        XCTAssertEqual(MenuBarStatusFormatter.symbolName(for: .day), "sun.max.fill")
        XCTAssertEqual(MenuBarStatusFormatter.symbolName(for: .sunset), "sunset.fill")
        XCTAssertEqual(MenuBarStatusFormatter.symbolName(for: .night), "moon.stars.fill")
    }

    func testMinimalModeHasNoSymbolAndMusicSwitchesToTheEqualiser() {
        XCTAssertNil(MenuBarStatusFormatter.symbolName(for: MenuBarStatusInput(mode: .minimal)))
        XCTAssertEqual(
            MenuBarStatusFormatter.symbolName(
                for: MenuBarStatusInput(mode: .nowPlaying, phase: .night, isTrackPlaying: true)
            ),
            "waveform"
        )
        XCTAssertEqual(
            MenuBarStatusFormatter.symbolName(
                for: MenuBarStatusInput(mode: .nowPlaying, phase: .night, isTrackPlaying: false)
            ),
            "moon.stars.fill"
        )
    }

    func testAccessibilityLabelCombinesToneAndGuardLine() {
        let input = MenuBarStatusInput(engine: .aerial, pauseReason: .lowPowerMode)
        XCTAssertEqual(
            MenuBarStatusFormatter.accessibilityLabel(input),
            "Wijeti — Paused by a guard — Paused · Low Power Mode"
        )
    }
}
