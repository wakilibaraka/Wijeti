import XCTest

@testable import WijetiCore
@testable import WijetiMacOS

@MainActor
final class StudioNavigationTests: XCTestCase {
    private var scratch: URL!
    private var host: HostApp!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-studio-nav-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let platform = AppKitPlatform(serverResources: scratch)
        host = HostApp(
            platform: platform,
            widgetDirectory: scratch.appendingPathComponent("widgets", isDirectory: true),
            settingsDirectory: scratch.appendingPathComponent("settings", isDirectory: true),
            port: nil,
            loginShell: false,
            pollInterval: 3600
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    func testStudioDefaultsToHomeAndSyncsDynamicCreator() {
        let model = WidgetLibraryModel(host: host, presetsDirectory: scratch)
        XCTAssertEqual(model.selectedSection, .home)

        model.showDynamicCreator = true
        XCTAssertEqual(model.selectedSection, .dynamicCreator)

        model.showDynamicCreator = false
        XCTAssertEqual(model.selectedSection, .allWidgets)
    }

    func testSelectingPresetFromHomeRoutesToWidgetGallery() {
        let model = WidgetLibraryModel(host: host, presetsDirectory: scratch)
        XCTAssertEqual(model.selectedSection, .home)

        let preset = Preset(
            id: "digital-clock",
            title: "Digital Clock",
            category: "Clock",
            description: "Clock",
            entry: "index.jsx",
            source: "Bundled"
        )
        model.select(preset, navigateToGallery: false)
        XCTAssertEqual(model.selectedSection, .home)

        model.select(preset)
        XCTAssertEqual(model.selectedSection, .allWidgets)
        XCTAssertEqual(model.selectedPreset?.id, "digital-clock")
    }

    func testSelectingPresetPreservesCategoryOrInstalledContext() {
        let model = WidgetLibraryModel(host: host, presetsDirectory: scratch)
        model.selectedSection = .category("Weather")

        let preset = Preset(
            id: "weather",
            title: "Weather",
            category: "Weather",
            description: "Weather",
            entry: "index.jsx",
            source: "Bundled"
        )
        model.select(preset)
        XCTAssertEqual(model.selectedSection, .category("Weather"))
    }
}
