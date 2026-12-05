import XCTest
@testable import WijetiCore

final class AutomationJSONCompatibilityTests: XCTestCase {
    private func decode(_ json: String) throws -> SceneAutomationRuleSet {
        try JSONDecoder().decode(SceneAutomationRuleSet.self, from: Data(json.utf8))
    }

    func testMinimalRuleGetsDefaults() throws {
        let set = try decode(#"{"rules":[{"id":"always","name":"Always Studio","scenePresetID":"studio-telemetry"}]}"#)
        let rule = try XCTUnwrap(set.rules.first)
        XCTAssertTrue(rule.isEnabled)
        XCTAssertEqual(rule.apps, [])
        XCTAssertNil(rule.hourRange)
        XCTAssertNil(rule.spaceID)
        XCTAssertNil(rule.minimumDisplays)
    }

    func testDisabledRuleWithoutOptionalFieldsDecodes() throws {
        let set = try decode(#"{"rules":[{"id":"a","scenePresetID":"studio-telemetry","isEnabled":false}]}"#)
        let rule = try XCTUnwrap(set.rules.first)
        XCTAssertFalse(rule.isEnabled)
        XCTAssertEqual(rule.name, "studio-telemetry")
    }

    func testUnknownFieldsAreIgnoredAndRuleStillResolves() throws {
        let set = try decode("""
        {"version":1,"rules":[{"id":"a","name":"Work","scenePresetID":"work","apps":["com.apple.Xcode"],"extra":"ignored"}]}
        """)
        let context = DesktopContext(date: Date(), frontmostBundleID: "com.apple.Xcode",
                                     spaceID: 1, displayCount: 1, isCalmDesktop: false)
        XCTAssertEqual(set.resolve(context)?.name, "Work")
    }

    func testStoreRoundTripsADecodedRule() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-automation-json-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = SceneAutomationStore(url: scratch.appendingPathComponent(SceneAutomationStore.fileName))
        try store.save(try decode(#"{"rules":[{"id":"a","scenePresetID":"studio-telemetry"}]}"#))
        XCTAssertEqual(store.load().rules.first?.id, "a")
        XCTAssertTrue(store.load().rules.first?.isEnabled ?? false)
    }
}
