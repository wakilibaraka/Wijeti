import XCTest
@testable import WijetiCore
@testable import WijetiMacOS

@MainActor
final class AutomationSettingsTests: XCTestCase {
    private var scratch: URL!
    private var store: SceneAutomationStore!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-automation-panel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        store = SceneAutomationStore(url: scratch.appendingPathComponent(SceneAutomationStore.fileName))
        try store.save(SceneAutomationRuleSet(rules: [
            SceneAutomationRule(id: "work", name: "Work desk", scenePresetID: "studio-telemetry",
                                hourRange: SceneAutomationHourRange(startMinute: 540, endMinute: 1020),
                                apps: ["com.apple.Xcode"]),
            SceneAutomationRule(id: "night", name: "Night", scenePresetID: "midnight-focus"),
        ]))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    func testPanelListsRulesAndSummaries() {
        let model = AutomationSettingsModel(settingsDirectory: scratch)
        XCTAssertEqual(model.rules.map(\.id), ["work", "night"])
        let summary = model.conditionSummary(for: model.rules[0])
        XCTAssertTrue(summary.contains("Xcode"), summary)
        XCTAssertTrue(summary.contains("09:00"), summary)
        XCTAssertEqual(model.conditionSummary(for: model.rules[1]),
                       WijetiL10n.localized(.automationAnyContext))
        XCTAssertEqual(model.rules.count, 2)
    }

    func testTogglingPersistsAndNotifiesTheRunningMonitor() throws {
        let model = AutomationSettingsModel(settingsDirectory: scratch)
        let changed = expectation(forNotification: SceneAutomationStore.didChangeNotification,
                                  object: nil, handler: nil)

        model.setEnabled("work", enabled: false)
        wait(for: [changed], timeout: 2)

        let reloaded = store.load()
        XCTAssertEqual(reloaded.rules.first(where: { $0.id == "work" })?.isEnabled, false)
        XCTAssertEqual(reloaded.rules.first(where: { $0.id == "night" })?.isEnabled, true)
        XCTAssertEqual(model.rules.first(where: { $0.id == "work" })?.isEnabled, false)
    }

    func testDeletingARulePersists() {
        let model = AutomationSettingsModel(settingsDirectory: scratch)
        model.remove("night")
        XCTAssertEqual(store.load().rules.map(\.id), ["work"])
        XCTAssertEqual(model.rules.map(\.id), ["work"])
    }

    func testActionLinksMatchTheRouterGrammar() {
        let model = AutomationSettingsModel(settingsDirectory: scratch)
        for link in model.actionLinks {
            XCTAssertNotNil(WijetiURLRouter.action(from: URL(string: link.url)!), link.url)
        }
        XCTAssertTrue(model.actionLinks.contains { $0.url.hasPrefix("wijeti://scene/") })
        XCTAssertTrue(model.actionLinks.contains { $0.url == "wijeti://calm/on" })
        XCTAssertTrue(model.actionLinks.contains { $0.url == "wijeti://playback/pause" })
    }

    func testMissingSceneIsNamedHonestly() {
        let model = AutomationSettingsModel(settingsDirectory: scratch)
        XCTAssertEqual(model.sceneName(for: "does-not-exist"),
                       WijetiL10n.localized(.automationMissingScene))
        XCTAssertEqual(model.sceneName(for: "studio-telemetry"), "Studio Telemetry")
    }
}
