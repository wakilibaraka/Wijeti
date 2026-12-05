import XCTest
@testable import WijetiCore

final class DesktopContextTests: XCTestCase {
    private func context(
        minute: Int = 600,
        app: String? = nil,
        space: Int? = nil,
        displays: Int = 1,
        calm: Bool = false
    ) -> DesktopContext {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 5
        components.hour = minute / 60
        components.minute = minute % 60
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: components)!
        return DesktopContext(date: date, frontmostBundleID: app, spaceID: space,
                              displayCount: displays, isCalmDesktop: calm)
    }

    func testHourRangeHandlesWrapAndAllDay() {
        let work = SceneAutomationHourRange(startMinute: 9 * 60, endMinute: 17 * 60)
        XCTAssertTrue(work.contains(minute: 9 * 60))
        XCTAssertTrue(work.contains(minute: 16 * 60 + 59))
        XCTAssertFalse(work.contains(minute: 17 * 60))
        XCTAssertFalse(work.contains(minute: 8 * 60 + 59))

        let night = SceneAutomationHourRange(startMinute: 22 * 60, endMinute: 6 * 60)
        XCTAssertTrue(night.contains(minute: 23 * 60))
        XCTAssertTrue(night.contains(minute: 5 * 60 + 59))
        XCTAssertFalse(night.contains(minute: 12 * 60))

        let allDay = SceneAutomationHourRange(startMinute: 0, endMinute: 0)
        XCTAssertTrue(allDay.contains(minute: 0))
        XCTAssertTrue(allDay.contains(minute: 1439))
    }

    func testRuleMatchesAppCaseInsensitively() {
        let rule = SceneAutomationRule(name: "Work", scenePresetID: "s", apps: ["com.apple.Xcode"])
        XCTAssertTrue(rule.matches(context(app: "com.apple.xcode")))
        XCTAssertFalse(rule.matches(context(app: "com.apple.Safari")))
        XCTAssertFalse(rule.matches(context(app: nil)))
    }

    func testRuleMatchesSpaceAndDisplayCount() {
        let rule = SceneAutomationRule(name: "Lounge", scenePresetID: "s", spaceID: 4, minimumDisplays: 2)
        XCTAssertTrue(rule.matches(context(space: 4, displays: 2)))
        XCTAssertFalse(rule.matches(context(space: 5, displays: 2)))
        XCTAssertFalse(rule.matches(context(space: 4, displays: 1)))
    }

    func testDisabledRuleIsSkippedForTheNextMatch() {
        let set = SceneAutomationRuleSet(rules: [
            SceneAutomationRule(name: "Off", scenePresetID: "a", isEnabled: false),
            SceneAutomationRule(name: "Any", scenePresetID: "b"),
        ])
        XCTAssertEqual(set.resolve(context())?.scenePresetID, "b")
    }

    func testFirstMatchingRuleWins() {
        let set = SceneAutomationRuleSet(rules: [
            SceneAutomationRule(name: "Night", scenePresetID: "night",
                                hourRange: SceneAutomationHourRange(startMinute: 22 * 60, endMinute: 6 * 60)),
            SceneAutomationRule(name: "Default", scenePresetID: "day"),
        ])
        XCTAssertEqual(set.resolve(context(minute: 2 * 60))?.scenePresetID, "night")
        XCTAssertEqual(set.resolve(context(minute: 12 * 60))?.scenePresetID, "day")
    }

    func testDriverAppliesOnceAndWaitsForTheContextToLeave() {
        let rules = SceneAutomationRuleSet(rules: [
            SceneAutomationRule(name: "Work", scenePresetID: "work", apps: ["com.apple.Xcode"]),
        ])
        var driver = SceneAutomationDriver()
        let working = context(app: "com.apple.Xcode")
        XCTAssertEqual(driver.decide(context: working, rules: rules)?.sceneID, "work")
        // Same rule, same context: a manual pick in between must survive the next tick.
        XCTAssertNil(driver.decide(context: working, rules: rules))

        driver.noteContext(context(app: "com.apple.Safari"), rules: rules)
        XCTAssertNil(driver.decide(context: context(app: "com.apple.Safari"), rules: rules))
        // Back to work: the rule fires again because the context left and returned.
        XCTAssertEqual(driver.decide(context: working, rules: rules)?.sceneID, "work")
    }

    func testDriverIgnoresContextsWithNoMatchingRule() {
        let rules = SceneAutomationRuleSet(rules: [
            SceneAutomationRule(name: "Night", scenePresetID: "night", apps: ["com.apple.music"]),
        ])
        var driver = SceneAutomationDriver()
        XCTAssertNil(driver.decide(context: context(app: "com.apple.Xcode"), rules: rules))
        XCTAssertNil(driver.lastAppliedRuleID)
    }

    func testStoreRoundTripsAndReplacesByID() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-automations-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SceneAutomationStore(url: directory.appendingPathComponent("Automations.json"))

        XCTAssertTrue(store.load().rules.isEmpty)
        try store.add(SceneAutomationRule(id: "a", name: "A", scenePresetID: "one"))
        try store.add(SceneAutomationRule(id: "b", name: "B", scenePresetID: "two"))
        try store.add(SceneAutomationRule(id: "a", name: "A2", scenePresetID: "three"))

        let loaded = store.load()
        XCTAssertEqual(loaded.rules.map(\.id), ["a", "b"])
        XCTAssertEqual(loaded.rules.first?.scenePresetID, "three")

        try store.remove(id: "a")
        XCTAssertEqual(store.load().rules.map(\.id), ["b"])
    }
}

final class SpaceSceneMapTests: XCTestCase {
    func testExplicitBindingWinsAndUnknownSpaceFallsBack() {
        var map = SpaceSceneMap(scenesBySpace: [2: "coding"])
        XCTAssertEqual(map.scene(for: 2), "coding")
        XCTAssertNil(map.scene(for: 3))
        XCTAssertNil(map.scene(for: nil))
        XCTAssertEqual(map.resolvedScene(for: 3, globalSceneID: "fuji"), "fuji")
        XCTAssertEqual(map.resolvedScene(for: nil, globalSceneID: "fuji"), "fuji")

        map.bind(spaceID: 3, sceneID: "lounge")
        XCTAssertEqual(map.resolvedScene(for: 3, globalSceneID: "fuji"), "lounge")
        map.bind(spaceID: 3, sceneID: "  ")
        XCTAssertEqual(map.resolvedScene(for: 3, globalSceneID: "fuji"), "fuji")
    }

    func testStoreRoundTripsSpaceBindings() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-spaces-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SpaceSceneMapStore(url: directory.appendingPathComponent(SpaceSceneMap.fileName))
        try store.bind(spaceID: 7, sceneID: "midnight")
        XCTAssertEqual(store.load().scene(for: 7), "midnight")
        try store.bind(spaceID: 7, sceneID: nil)
        XCTAssertNil(store.load().scene(for: 7))
    }
}

final class AudioLevelsTests: XCTestCase {
    func testLevelsClampAndSilenceIsNeutral() {
        let loud = AudioLevels(bass: 2, mid: -1, treble: .nan)
        XCTAssertEqual(loud.bass, 1)
        XCTAssertEqual(loud.mid, 0)
        XCTAssertEqual(loud.treble, 0)
        XCTAssertEqual(AudioLevels.silent.clockGain(), 1)
    }

    func testClockGainIsCapped() {
        let loud = AudioLevels(bass: 1, mid: 1, treble: 1)
        XCTAssertEqual(loud.clockGain(maximum: 1.35), 1.35, accuracy: 0.0001)
        let soft = AudioLevels(bass: 0.5)
        XCTAssertGreaterThan(soft.clockGain(), 1)
        XCTAssertLessThanOrEqual(soft.clockGain(), 1.35)
    }

    func testSmoothingMovesTowardsTheNewReadingOnly() {
        let start = AudioLevels(bass: 0)
        let next = AudioLevels(bass: 1)
        XCTAssertEqual(start.smoothed(towards: next, factor: 0.25).bass, 0.25, accuracy: 0.0001)
        XCTAssertEqual(start.smoothed(towards: next, factor: 5).bass, 1, accuracy: 0.0001)
        XCTAssertEqual(start.smoothed(towards: next, factor: -1).bass, 0, accuracy: 0.0001)
    }

    func testSyntheticSourceIsDrivenByTheCaller() {
        let source = SyntheticAudioLevelSource()
        XCTAssertTrue(source.levels.isSilent)
        source.set(AudioLevels(bass: 0.4, mid: 0.2, treble: 0.1))
        XCTAssertEqual(source.levels.peak, 0.4)
    }
}

final class WidgetDropTargetTests: XCTestCase {
    func testReadsDeclaredKindsAndIgnoresUnknownOnes() {
        XCTAssertEqual(WidgetDropTarget(raw: ["image", "text"])?.kinds, [.image, .text])
        XCTAssertEqual(WidgetDropTarget(raw: "file")?.kinds, [.file])
        XCTAssertEqual(WidgetDropTarget(raw: ["image", "pdf"])?.kinds, [.image])
        XCTAssertNil(WidgetDropTarget(raw: ["pdf"]))
        XCTAssertNil(WidgetDropTarget(raw: nil))
    }
}
