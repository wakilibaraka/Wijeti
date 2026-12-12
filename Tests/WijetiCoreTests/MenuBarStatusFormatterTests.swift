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
        XCTAssertEqual(prefs.mode, .adaptive)
        XCTAssertFalse(prefs.calmDesktop)
        // Interaction is opt-in: an unset key must keep the desktop clickable through widgets.
        XCTAssertFalse(prefs.interactiveWidgets)
        XCTAssertEqual(prefs.activeScenePresetID, MenuBarPreferences.defaultScenePresetID)
        // Artwork is opt-out: an unset key must keep the cover visible.
        XCTAssertTrue(prefs.showsArtwork)
        XCTAssertEqual(prefs.temperatureUnit, .matchWidgets)
    }

    func testPreferencesRoundTrip() {
        let defaults = scratchDefaults()
        let saved = MenuBarPreferences(
            mode: .weatherGlance,
            calmDesktop: true,
            activeScenePresetID: "midnight-focus",
            interactiveWidgets: true,
            showsArtwork: false,
            temperatureUnit: .fahrenheit
        )
        saved.save(defaults: defaults)
        XCTAssertEqual(MenuBarPreferences.load(defaults: defaults), saved)
    }

    func testAnUnknownPersistedModeFallsBackToTheDefault() {
        let defaults = scratchDefaults()
        defaults.set("someFutureMode", forKey: MenuBarPreferences.modeKey)
        XCTAssertEqual(MenuBarPreferences.load(defaults: defaults).mode, .adaptive)
    }

    func testTemperatureUnitResolution() {
        XCTAssertTrue(MenuBarTemperatureUnit.matchWidgets.usesFahrenheit(widgetValue: true))
        XCTAssertFalse(MenuBarTemperatureUnit.matchWidgets.usesFahrenheit(widgetValue: false))
        XCTAssertFalse(MenuBarTemperatureUnit.celsius.usesFahrenheit(widgetValue: true))
        XCTAssertTrue(MenuBarTemperatureUnit.fahrenheit.usesFahrenheit(widgetValue: false))
    }

    func testAdaptiveContentPriority() {
        let music = MenuBarStatusInput(
            mode: .adaptive,
            engine: .depth,
            pauseReason: .hidden,
            coverage: 0.74,
            temperatureCelsius: 24,
            trackTitle: "Everything In Its Right Place",
            isTrackPlaying: true
        )
        XCTAssertEqual(
            MenuBarStatusFormatter.adaptiveContent(for: music),
            .music(title: "Everything In Its")
        )

        let guarded = MenuBarStatusInput(
            mode: .adaptive,
            engine: .aerial,
            pauseReason: .hidden,
            coverage: 0.74,
            temperatureCelsius: 24
        )
        XCTAssertEqual(
            MenuBarStatusFormatter.adaptiveContent(for: guarded),
            .guarded(reason: "74% covered")
        )

        let weather = MenuBarStatusInput(
            mode: .adaptive,
            engine: .depth,
            temperatureCelsius: 24
        )
        XCTAssertEqual(
            MenuBarStatusFormatter.adaptiveContent(for: weather),
            .weather(temperature: "24°")
        )

        let phase = MenuBarStatusInput(mode: .adaptive, engine: .depth)
        XCTAssertEqual(MenuBarStatusFormatter.adaptiveContent(for: phase), .phase)

        let mark = MenuBarStatusInput(mode: .adaptive, engine: .none)
        XCTAssertEqual(MenuBarStatusFormatter.adaptiveContent(for: mark), .mark)
    }

    /// Walks the whole priority order and proves each lower rung wins only when every rung above
    /// it is unavailable. This is the contract the adaptive item promises.
    func testAdaptivePriorityFallsThroughEachRungInOrder() {
        // Music outranks a guard reason, weather and the phase, all at once.
        let everything = MenuBarStatusInput(
            mode: .adaptive,
            engine: .aerial,
            pauseReason: .hidden,
            coverage: 0.74,
            temperatureCelsius: 24,
            trackTitle: "Song",
            isTrackPlaying: true
        )
        XCTAssertEqual(MenuBarStatusFormatter.adaptiveContent(for: everything), .music(title: "Song"))

        // A blank title is not music, so the guard takes over.
        let blankTitle = MenuBarStatusInput(
            mode: .adaptive,
            engine: .aerial,
            pauseReason: .lowPowerMode,
            temperatureCelsius: 24,
            trackTitle: "   ",
            isTrackPlaying: true
        )
        XCTAssertEqual(
            MenuBarStatusFormatter.adaptiveContent(for: blankTitle),
            .guarded(reason: "Low Power Mode")
        )

        // A guard outranks a weather reading.
        let guardOverWeather = MenuBarStatusInput(
            mode: .adaptive,
            engine: .aerial,
            pauseReason: .thermalPressure,
            temperatureCelsius: 24
        )
        XCTAssertEqual(
            MenuBarStatusFormatter.adaptiveContent(for: guardOverWeather),
            .guarded(reason: "Thermal pressure")
        )

        // Weather outranks the phase.
        let weatherOverPhase = MenuBarStatusInput(
            mode: .adaptive,
            phase: .night,
            engine: .aerial,
            temperatureCelsius: 24
        )
        XCTAssertEqual(
            MenuBarStatusFormatter.adaptiveContent(for: weatherOverPhase),
            .weather(temperature: "24°")
        )

        // A paused player, no guard and no reading, leaves only the phase.
        let pausedOnly = MenuBarStatusInput(
            mode: .adaptive,
            engine: .aerial,
            isPaused: true,
            trackTitle: "Song",
            isTrackPlaying: false
        )
        XCTAssertEqual(MenuBarStatusFormatter.adaptiveContent(for: pausedOnly), .phase)

        // Nothing active is the last rung: no engine and no reading.
        XCTAssertEqual(
            MenuBarStatusFormatter.adaptiveContent(for: MenuBarStatusInput(mode: .adaptive)),
            .mark
        )
    }

    func testAdaptiveManualPauseDoesNotClaimAGuard() {
        let manual = MenuBarStatusInput(
            mode: .adaptive,
            engine: .aerial,
            isPaused: true,
            pauseReason: .hidden,
            coverage: 0.74
        )
        XCTAssertEqual(MenuBarStatusFormatter.adaptiveContent(for: manual), .phase)
    }

    func testAdaptiveTitleAndSymbolFollowTheChosenContent() {
        let music = MenuBarStatusInput(
            mode: .adaptive,
            phase: .night,
            engine: .depth,
            trackTitle: "Short Song",
            isTrackPlaying: true
        )
        XCTAssertEqual(MenuBarStatusFormatter.title(for: music), "Short Song")
        XCTAssertEqual(MenuBarStatusFormatter.symbolName(for: music), "waveform")

        let mark = MenuBarStatusInput(mode: .adaptive, engine: .none)
        XCTAssertNil(MenuBarStatusFormatter.title(for: mark))
        XCTAssertNil(MenuBarStatusFormatter.symbolName(for: mark))

        let guarded = MenuBarStatusInput(
            mode: .adaptive,
            engine: .aerial,
            pauseReason: .hidden,
            coverage: 0.74
        )
        XCTAssertEqual(MenuBarStatusFormatter.symbolName(for: guarded), "pause.circle.fill")
    }

    func testAdaptiveGuardUsesTheReasonTitleOutsideOcclusion() {
        let input = MenuBarStatusInput(
            mode: .adaptive,
            engine: .aerial,
            pauseReason: .lowPowerMode
        )
        XCTAssertEqual(
            MenuBarStatusFormatter.adaptiveContent(for: input),
            .guarded(reason: "Low Power Mode")
        )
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
        XCTAssertEqual(MenuBarStatusFormatter.symbolName(for: .night), "moon.fill")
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
            "moon.fill"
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
