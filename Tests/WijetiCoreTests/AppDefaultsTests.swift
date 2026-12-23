import XCTest
@testable import WijetiCore

final class AppDefaultsTests: XCTestCase {
    override func tearDown() {
        AppDefaults.resetForTesting()
        super.tearDown()
    }

    func testIsolatedSuiteDoesNotTouchStandardDefaults() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-defaults-\(UUID().uuidString)")
        let key = "com.wijeti.test.isolation.\(UUID().uuidString)"
        defer {
            AppDefaults.discardIsolatedSuite()
            UserDefaults.standard.removeObject(forKey: key)
            try? FileManager.default.removeItem(at: directory)
        }

        let suite = AppDefaults.isolate(settingsDirectory: directory)
        XCTAssertTrue(AppDefaults.isIsolated)
        XCTAssertFalse(AppDefaults.current === UserDefaults.standard)

        AppDefaults.current.set("isolated", forKey: key)
        XCTAssertEqual(AppDefaults.current.string(forKey: key), "isolated")
        XCTAssertNil(UserDefaults.standard.object(forKey: key))
        XCTAssertEqual(UserDefaults(suiteName: suite)?.string(forKey: key), "isolated")

        AppDefaults.discardIsolatedSuite()
        XCTAssertFalse(AppDefaults.isIsolated)
        XCTAssertTrue(AppDefaults.current === UserDefaults.standard)
        XCTAssertNil(UserDefaults(suiteName: suite)?.object(forKey: key))
    }

    func testSameSettingsDirectoryAlwaysMapsToSameSuite() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-defaults-stable")
        defer { AppDefaults.resetForTesting() }
        let first = AppDefaults.isolate(settingsDirectory: directory)
        let second = AppDefaults.isolate(settingsDirectory: directory)
        XCTAssertEqual(first, second)
        XCTAssertTrue(first.hasPrefix(AppDefaults.isolatedSuitePrefix))
    }

    func testKatiKatiImportIsSkippedInIsolatedRuns() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-defaults-import-\(UUID().uuidString)")
        defer {
            AppDefaults.discardIsolatedSuite()
            try? FileManager.default.removeItem(at: directory)
        }
        AppDefaults.isolate(settingsDirectory: directory)
        XCTAssertNil(KatiKatiDefaultsImporter.runIfNeeded())
    }
}
