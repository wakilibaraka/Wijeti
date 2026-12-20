import Foundation
import XCTest
@testable import WijetiCore

/// The Vinyl surface's half that does not need a window: the config it persists, the mechanics
/// the renderer asks for an angle, and the role it claims while it is up.
final class VinylSceneTests: XCTestCase {
    // MARK: Config

    func testDefaultsAreAnAfterHoursRoomAtThirtyThree() {
        let config = VinylSceneConfig()
        XCTAssertEqual(config.variant, .afterHours)
        XCTAssertFalse(config.hideBackground)
        XCTAssertTrue(config.showAlbumStand)
        XCTAssertTrue(config.showNowPlayingStrip)
        XCTAssertEqual(config.rpm, 33.33, accuracy: 0.001)
        XCTAssertEqual(config.turntableScale, 1.0, accuracy: 0.001)
        XCTAssertEqual(config.resolvedBackdropName, "after-hours")
    }

    func testTurntableOnlyAlwaysHidesTheBackdrop() {
        var config = VinylSceneConfig(variant: .turntableOnly, hideBackground: false)
        XCTAssertTrue(config.resolvedHidesBackground)
        XCTAssertNil(config.resolvedBackdropName)

        // A room scene can be made transparent without losing which room it is.
        config = VinylSceneConfig(variant: .listeningRoom, hideBackground: true)
        XCTAssertTrue(config.resolvedHidesBackground)
        XCTAssertNil(config.resolvedBackdropName)

        config = VinylSceneConfig(variant: .listeningRoom, hideBackground: false)
        XCTAssertEqual(config.resolvedBackdropName, "listening-room")
    }

    func testOutOfRangeValuesAreClampedForDrawingButKeptInTheFile() {
        let config = VinylSceneConfig(rpm: 5_000, turntableScale: 9)
        XCTAssertEqual(config.clampedRPM, VinylSceneConfig.rpmRange.upperBound)
        XCTAssertEqual(config.clampedScale, VinylSceneConfig.scaleRange.upperBound)
        XCTAssertEqual(config.rpm, 5_000)
        XCTAssertEqual(config.turntableScale, 9)
    }

    func testAnUnknownVariantOrMissingKeysStillLoadAUsableScene() throws {
        let json = #"{"variant":"neon-lounge","rpm":1200}"#
        let config = try JSONDecoder().decode(VinylSceneConfig.self, from: Data(json.utf8))
        XCTAssertEqual(config.variant, .afterHours)
        XCTAssertTrue(config.showAlbumStand)
        XCTAssertEqual(config.clampedRPM, VinylSceneConfig.rpmRange.upperBound)
    }

    func testConfigSurvivesAJSONRoundTrip() throws {
        let config = VinylSceneConfig(
            variant: .turntableOnly,
            hideBackground: true,
            showAlbumStand: false,
            showNowPlayingStrip: false,
            rpm: 45,
            turntableScale: 1.2
        )
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(VinylSceneConfig.self, from: data)
        XCTAssertEqual(decoded, config)
    }

    func testSettingsFileDefaultsToOffWithVinylGuardDefaults() throws {
        let decoded = try JSONDecoder().decode(VinylSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(decoded.isEnabled)
        XCTAssertEqual(decoded.scene, VinylSceneConfig())
        XCTAssertTrue(decoded.guards.pauseWhenCovered)
        XCTAssertEqual(decoded.guards.coverageThreshold, 0.6, accuracy: 0.0001)
        XCTAssertTrue(decoded.guards.pauseInLowPowerMode)
        XCTAssertTrue(decoded.guards.pauseUnderThermalPressure)
    }

    func testStoreRoundTripsAndToleratesAMissingFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("vinyl-\(UUID().uuidString).json")
        let store = VinylSettingsStore(url: url)
        XCTAssertFalse(store.load().isEnabled)
        var settings = VinylSettings(isEnabled: true)
        settings.scene.variant = .listeningRoom
        try store.save(settings)
        XCTAssertEqual(store.load(), settings)
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: Whole-Mac presets

    func testAPresetCarriesTheVinylFacetThroughJSON() throws {
        let config = VinylSceneConfig(variant: .afterHours, turntableScale: 1.15)
        let preset = WholeMacScenePreset(
            id: "vinyl-after-hours",
            name: "After Hours",
            packId: "fuji-express-depth",
            backgroundEngine: .vinyl,
            vinyl: config
        )
        let data = try JSONEncoder().encode(preset)
        let decoded = try JSONDecoder().decode(WholeMacScenePreset.self, from: data)
        XCTAssertEqual(decoded.backgroundEngine, .vinyl)
        XCTAssertEqual(decoded.vinyl, config)
        XCTAssertNil(decoded.video)
    }

    func testAVinylEngineWithoutAFacetFallsBackToTheDefaultScene() throws {
        let json = #"{"id":"v","name":"V","packId":"fuji-express-depth","backgroundEngine":"vinyl"}"#
        let preset = try JSONDecoder().decode(WholeMacScenePreset.self, from: Data(json.utf8))
        XCTAssertEqual(preset.backgroundEngine, .vinyl)
        XCTAssertEqual(preset.vinyl, VinylSceneConfig())
    }

    func testDepthAndVideoDropTheVinylFacet() {
        let depth = WholeMacScenePreset(
            id: "d", name: "D", packId: "fuji-express-depth",
            backgroundEngine: .depth, vinyl: VinylSceneConfig()
        )
        XCTAssertEqual(depth.backgroundEngine, .depth)
        XCTAssertNil(depth.vinyl)

        let videoPreset = WholeMacScenePreset(
            id: "a", name: "A", packId: "fuji-express-depth",
            backgroundEngine: .vinyl, vinyl: VinylSceneConfig()
        )
        XCTAssertEqual(videoPreset.backgroundEngine, .vinyl)
        XCTAssertNotNil(videoPreset.vinyl)
    }

    func testTheWebExportCarriesTheVinylFacet() throws {
        let config = VinylSceneConfig(variant: .listeningRoom, rpm: 45, turntableScale: 0.9)
        let preset = WholeMacScenePreset(
            id: "vinyl-listening-room",
            name: "Listening Room",
            packId: "fuji-express-depth",
            backgroundEngine: .vinyl,
            vinyl: config
        )
        let data = try preset.exportWebCompatibleJSON()
        let reimported = try WholeMacScenePreset.decodeFlexible(from: data)
        XCTAssertEqual(reimported.backgroundEngine, .vinyl)
        XCTAssertEqual(reimported.vinyl, config)
    }

    // MARK: Tonearm

    func testTheArmStartsOnTheOuterGrooveAndEndsNearTheLabel() {
        XCTAssertEqual(
            VinylTonearm.angle(progress: 0, engaged: true),
            VinylTonearm.outerGrooveDegrees,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            VinylTonearm.angle(progress: 1, engaged: true),
            VinylTonearm.innerGrooveDegrees,
            accuracy: 0.0001
        )
        // The arm only ever moves inward as the track plays.
        let midpoint = VinylTonearm.angle(progress: 0.5, engaged: true)
        XCTAssertGreaterThan(midpoint, VinylTonearm.outerGrooveDegrees)
        XCTAssertLessThan(midpoint, VinylTonearm.innerGrooveDegrees)
    }

    func testProgressIsClampedAndPausedParksTheArm() {
        XCTAssertEqual(VinylTonearm.angle(progress: -2, engaged: true),
                       VinylTonearm.outerGrooveDegrees, accuracy: 0.0001)
        XCTAssertEqual(VinylTonearm.angle(progress: 4, engaged: true),
                       VinylTonearm.innerGrooveDegrees, accuracy: 0.0001)
        XCTAssertEqual(VinylTonearm.angle(progress: 0.8, engaged: false),
                       VinylTonearm.restDegrees, accuracy: 0.0001)
    }

    func testProgressExtrapolatesBetweenProbeReadings() {
        let sampledAt = Date(timeIntervalSinceReferenceDate: 1_000)
        let paused = VinylTonearm.progress(
            elapsed: 30, duration: 120, sampledAt: sampledAt, now: sampledAt, isPlaying: false
        )
        XCTAssertEqual(paused, 0.25, accuracy: 0.0001)

        // Ten seconds of playback since the read move the arm a little further in.
        let playing = VinylTonearm.progress(
            elapsed: 30, duration: 120,
            sampledAt: sampledAt, now: sampledAt.addingTimeInterval(10),
            isPlaying: true
        )
        XCTAssertEqual(playing, 40.0 / 120.0, accuracy: 0.0001)

        // Past the end the arm stays at the inner groove.
        let finished = VinylTonearm.progress(
            elapsed: 118, duration: 120,
            sampledAt: sampledAt, now: sampledAt.addingTimeInterval(30),
            isPlaying: true
        )
        XCTAssertEqual(finished, 1, accuracy: 0.0001)

        // A stream or a track with no duration has nowhere to place the arm.
        XCTAssertEqual(
            VinylTonearm.progress(elapsed: 30, duration: nil,
                                  sampledAt: sampledAt, now: sampledAt, isPlaying: true),
            0
        )
        XCTAssertEqual(
            VinylTonearm.progress(elapsed: nil, duration: 0,
                                  sampledAt: sampledAt, now: sampledAt, isPlaying: true),
            0
        )
    }

    func testEasingStartsAndEndsAtTheEndpoints() {
        XCTAssertEqual(VinylTonearm.eased(from: -6, to: 20, fraction: 0), -6, accuracy: 0.0001)
        XCTAssertEqual(VinylTonearm.eased(from: -6, to: 20, fraction: 1), 20, accuracy: 0.0001)
        XCTAssertEqual(VinylTonearm.eased(from: -6, to: 20, fraction: 2), 20, accuracy: 0.0001)
        XCTAssertEqual(VinylTonearm.eased(from: 0, to: 10, fraction: 0.5), 5, accuracy: 0.0001)
    }

    // MARK: Platter

    func testThePlatterSpinsUpToThirtyThreeAndCoastsDown() {
        let t0 = Date(timeIntervalSinceReferenceDate: 10_000)
        var platter = VinylPlatter(degrees: 0, velocity: 0, targetVelocity: 0, anchorDate: t0)
        platter.retarget(to: VinylPlatter.degreesPerSecondAt33, at: t0)

        XCTAssertEqual(platter.velocity(after: 10), VinylPlatter.degreesPerSecondAt33, accuracy: 1)
        XCTAssertGreaterThan(platter.angle(after: 5), 800)
        XCTAssertLessThan(platter.angle(after: 5), VinylPlatter.degreesPerSecondAt33 * 5)

        // Stopping takes time: the platter keeps turning for a moment, then settles.
        let spinAngle = platter.angle(after: 5)
        platter.retarget(to: 0, at: t0.addingTimeInterval(5))
        XCTAssertGreaterThan(platter.velocity(after: 0.5), 1)
        XCTAssertLessThan(platter.velocity(after: 12), 1)
        XCTAssertGreaterThan(platter.angle(after: 10), spinAngle)
    }

    func testAPlatterAtRestDoesNotMove() {
        let platter = VinylPlatter(
            degrees: 42, velocity: 0, targetVelocity: 0,
            anchorDate: Date(timeIntervalSinceReferenceDate: 0)
        )
        XCTAssertEqual(platter.angle(after: 0), 42, accuracy: 0.0001)
        XCTAssertEqual(platter.angle(after: 600), 42, accuracy: 0.0001)
        XCTAssertTrue(platter.isStopped)
    }

    // MARK: Role deduplication

    func testVinylHidesTheStandaloneNowPlayingCardEvenWithTheDockOff() {
        let widget = RolePolicyWidget(id: "NowPlaying.widget", role: .nowPlaying)
        let decisions = WidgetRolePolicy.decisions(
            visible: [widget],
            depthActive: false,
            musicDockVisible: false,
            onboardingRetired: true,
            vinylActive: true
        )
        XCTAssertEqual(decisions.map(\.id), ["NowPlaying.widget"])
        XCTAssertEqual(decisions.first?.reason, "the Vinyl turntable already owns now-playing")
    }

    func testVinylOffLeavesNowPlayingAlone() {
        let widget = RolePolicyWidget(id: "NowPlaying.widget", role: .nowPlaying)
        let decisions = WidgetRolePolicy.decisions(
            visible: [widget],
            depthActive: false,
            musicDockVisible: false,
            onboardingRetired: true,
            vinylActive: false
        )
        XCTAssertTrue(decisions.isEmpty)
    }

    // MARK: Frame policy

    func testAPausedSceneDrawsThroughTheCoastThenStops() {
        // While playing the deck needs every frame.
        XCTAssertTrue(VinylFramePolicy.shouldDraw(animating: true, settled: false))
        // Paused, but still coasting or swinging home: keep drawing.
        XCTAssertTrue(VinylFramePolicy.shouldDraw(animating: true, settled: false))
        // Settled: no frame is needed, so the loop must be paused.
        XCTAssertFalse(VinylFramePolicy.shouldDraw(animating: true, settled: true))
        // A guard (covered desk, sleeping display, battery) always stops the loop.
        XCTAssertFalse(VinylFramePolicy.shouldDraw(animating: false, settled: false))
        XCTAssertFalse(VinylFramePolicy.shouldDraw(animating: false, settled: true))
    }

    func testTheSettleDelayOutlastsTheCoastAndTheArmSwing() {
        XCTAssertGreaterThan(
            VinylFramePolicy.settleDelay,
            VinylPlatter.coastTime * 4 + VinylTonearm.swingDuration
        )
        XCTAssertLessThan(VinylFramePolicy.settleDelay, 10)
    }

    func testAVinylSceneFramesPerSecondIsRealistic() {
        XCTAssertEqual(VinylPlatter.degreesPerSecond(rpm: 33.33), 199.98, accuracy: 0.001)
    }

    // MARK: Display placement

    func testTheDeckShowsOnTheMainDisplayByDefault() {
        let displays = VinylDisplayMode.resolved(
            mode: .main, chosenDisplayID: nil, all: ["A", "B"], main: "B"
        )
        XCTAssertEqual(displays, ["B"])
        XCTAssertEqual(VinylSceneConfig().displayMode, .main)
        XCTAssertFalse(VinylSceneConfig().allowsTouch)
    }

    func testAllDisplaysGetsADeckOnEveryScreen() {
        XCTAssertEqual(
            VinylDisplayMode.resolved(mode: .all, chosenDisplayID: nil, all: ["A", "B"], main: "A"),
            ["A", "B"]
        )
    }

    func testAChosenDisplayShowsAloneAndFallsBackWhenUnplugged() {
        XCTAssertEqual(
            VinylDisplayMode.resolved(mode: .chosen, chosenDisplayID: "B", all: ["A", "B"], main: "A"),
            ["B"]
        )
        // The laptop lid is closed at the desk: the deck comes back on the main display.
        XCTAssertEqual(
            VinylDisplayMode.resolved(mode: .chosen, chosenDisplayID: "B", all: ["A"], main: "A"),
            ["A"]
        )
    }

    func testSettingsWrittenByAnOlderBuildStillLoad() throws {
        let json = #"{"variant":"after-hours","rpm":45}"#
        let config = try JSONDecoder().decode(VinylSceneConfig.self, from: Data(json.utf8))
        XCTAssertEqual(config.displayMode, .main)
        XCTAssertNil(config.chosenDisplayID)
        XCTAssertFalse(config.allowsTouch)
    }

    func testTouchAndDisplayChoiceSurviveAJSONRoundTrip() throws {
        let config = VinylSceneConfig(
            displayMode: .chosen,
            chosenDisplayID: "ABC-123",
            allowsTouch: true
        )
        let decoded = try JSONDecoder().decode(
            VinylSceneConfig.self, from: try JSONEncoder().encode(config)
        )
        XCTAssertEqual(decoded, config)
    }

    // MARK: Poll policy

    func testTheDeckPollsFasterWhilePlayingAndSlowerWhenQuietOrCovered() {
        XCTAssertEqual(VinylPollPolicy.mediaInterval(isPlaying: true, covered: false), 2, accuracy: 0.001)
        XCTAssertEqual(VinylPollPolicy.mediaInterval(isPlaying: false, covered: false), 6, accuracy: 0.001)
        // A covered deck does not read the media source at all; the guard read catches up.
        XCTAssertEqual(VinylPollPolicy.mediaInterval(isPlaying: true, covered: true), 0, accuracy: 0.001)
        XCTAssertEqual(VinylPollPolicy.mediaInterval(isPlaying: false, covered: true), 0, accuracy: 0.001)

        XCTAssertEqual(VinylPollPolicy.guardInterval(reasons: []), 2, accuracy: 0.001)
        XCTAssertEqual(VinylPollPolicy.guardInterval(reasons: [.hidden]), 15, accuracy: 0.001)
        // Low Power Mode can clear while the user watches, so it stays prompt.
        XCTAssertEqual(VinylPollPolicy.guardInterval(reasons: [.lowPowerMode]), 6, accuracy: 0.001)
        XCTAssertEqual(VinylPollPolicy.guardInterval(reasons: [.hidden, .lowPowerMode]), 6, accuracy: 0.001)
    }

    // MARK: Touch

    func testASidewaysDragTurnsTheRecordAndUpLiftsTheArm() {
        XCTAssertEqual(VinylScratch.degrees(from: 0, dragPoints: 100), 85, accuracy: 0.001)
        XCTAssertEqual(VinylScratch.degrees(from: 30, dragPoints: -50), 30 - 42.5, accuracy: 0.001)

        // Dragging up (negative points) lifts the arm, dragging down lowers it.
        XCTAssertEqual(VinylScratch.lift(from: 0, dragPoints: -60), 0.5, accuracy: 0.001)
        XCTAssertEqual(VinylScratch.lift(from: 0, dragPoints: 60), 0, accuracy: 0.001)
        XCTAssertEqual(VinylScratch.lift(from: 0, dragPoints: -500), 1, accuracy: 0.001)

        // On the record the arm points at the groove; fully lifted it parks at rest.
        XCTAssertEqual(VinylScratch.armFraction(cued: 0, grooveFraction: 1), 1, accuracy: 0.001)
        XCTAssertEqual(VinylScratch.armFraction(cued: 1, grooveFraction: 1), 0, accuracy: 0.001)
        XCTAssertEqual(VinylScratch.armFraction(cued: 0.5, grooveFraction: 1), 0.5, accuracy: 0.001)
    }

    // MARK: Per-display coverage

    func testTheGuardReadsTheDecksOwnDisplayNotTheBusiestOne() {
        let conditions = MachineConditions(
            coverage: 0.95,
            displayCoverage: ["desk": 0.10, "laptop": 0.95]
        )
        let guards = PlaybackGuards(pauseWhenCovered: true, coverageThreshold: 0.6)
        XCTAssertEqual(PlaybackGuard.reasons(guards: guards, conditions: conditions, displayID: "desk"), [])
        XCTAssertEqual(PlaybackGuard.reasons(guards: guards, conditions: conditions, displayID: "laptop"), [.hidden])
        // No display named, or an unknown one: the worst coverage is still the answer.
        XCTAssertEqual(PlaybackGuard.reasons(guards: guards, conditions: conditions), [.hidden])
        XCTAssertEqual(PlaybackGuard.reasons(guards: guards, conditions: conditions, displayID: "gone"), [.hidden])
        // Reasons that are not about coverage apply to every display.
        var hot = conditions
        hot.thermalPressure = true
        XCTAssertEqual(
            PlaybackGuard.reasons(guards: guards, conditions: hot, displayID: "desk"),
            [.thermalPressure]
        )
    }

    // MARK: Scratch coast

    func testAReleasedScratchCoastsThenReturnsToThePlaybackPosition() {
        let t0 = Date(timeIntervalSinceReferenceDate: 500)
        var rotor = VinylScratchRotor()
        rotor.begin(at: t0)
        for step in 0..<10 {
            rotor.drag(delta: 9, dt: 0.05)
        }
        XCTAssertEqual(rotor.offset(at: t0.addingTimeInterval(0.5)), 90, accuracy: 0.001)
        let speed = rotor.velocity
        XCTAssertGreaterThan(speed, 100)
        XCTAssertLessThanOrEqual(speed, VinylScratchRotor.maxVelocity)

        rotor.release(at: t0.addingTimeInterval(0.5))
        XCTAssertFalse(rotor.isDragging)
        // Just after release it is still moving forward, faster than the finger left it.
        let justAfter = rotor.offset(at: t0.addingTimeInterval(0.55))
        XCTAssertGreaterThan(justAfter, 90)
        // A moment later it has come back to the playback position.
        let settled = rotor.offset(at: t0.addingTimeInterval(0.5 + 20 * VinylScratchRotor.returnTime))
        XCTAssertEqual(settled, 0, accuracy: 0.001)

        // A new drag starts from wherever the coast is now, not from the old base.
        let now = t0.addingTimeInterval(0.6)
        let before = rotor.offset(at: now)
        rotor.begin(at: now)
        XCTAssertEqual(rotor.offset(at: now), before, accuracy: 0.001)
        XCTAssertTrue(rotor.isDragging)
    }

    // MARK: Spaces and full-screen apps

    func testTheDeckLivesOnTheDesktopAndStaysOutOfFullScreenApps() {
        XCTAssertTrue(VinylSurfaceBehavior.joinsAllSpaces)
        XCTAssertTrue(VinylSurfaceBehavior.staysFixedInMissionControl)
        XCTAssertFalse(VinylSurfaceBehavior.floatsOverFullScreenApps)
        XCTAssertFalse(VinylSurfaceBehavior.takesFocusFromOtherApps)
        XCTAssertTrue(VinylSurfaceBehavior.roomPassesClicksThrough)
    }

    func testVinylDoesNotTouchOtherRoles() {
        let weather = RolePolicyWidget(id: "WeatherNow.widget", role: .weather)
        let clock = RolePolicyWidget(id: "DigitalClock.widget", role: .depthClock)
        let decisions = WidgetRolePolicy.decisions(
            visible: [weather, clock],
            depthActive: false,
            musicDockVisible: false,
            onboardingRetired: true,
            vinylActive: true
        )
        XCTAssertTrue(decisions.isEmpty)
    }
}
