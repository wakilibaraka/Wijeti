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

    func testInspectorDefaultsToSceneAndSettingsFocusUpdatesHome() {
        let model = WidgetLibraryModel(host: host, presetsDirectory: scratch)
        XCTAssertEqual(model.inspectorTab, .scene)

        let preset = Preset(
            id: "digital-clock",
            title: "Digital Clock",
            category: "Clock",
            description: "Clock",
            entry: "index.jsx",
            source: "Bundled"
        )
        model.select(preset, navigateToGallery: false, switchInspectorTab: false)
        XCTAssertEqual(model.inspectorTab, .scene)

        let window = WidgetLibraryWindow(model: model)
        let before = model.settingsFocusRequestID
        model.selectedSection = .allWidgets
        window.focusHomeSettings()
        XCTAssertEqual(model.selectedSection, .settings)
        XCTAssertEqual(model.settingsFocusRequestID, before + 1)

        model.preferencesModel.setOverlapPolicy(.stack)
        XCTAssertEqual(model.preferencesModel.overlapPolicy, .stack)
        model.preferencesModel.setOverlapPolicy(.spread)
        XCTAssertEqual(model.preferencesModel.overlapPolicy, .spread)

        model.preferencesModel.setDeveloperMode(true)
        XCTAssertTrue(model.preferencesModel.developerMode)
        model.preferencesModel.setDeveloperMode(false)
        XCTAssertFalse(model.preferencesModel.developerMode)

        model.resetAllWidgetLayouts()
        XCTAssertEqual(model.status, "Reset widget layouts to defaults.")
    }

    func testEditLayoutWindowStaysBelowNormalApps() {
        let controller = WidgetLayoutEditorController(
            displayUUID: "test-display",
            workArea: CGRect(x: 0, y: 0, width: 1200, height: 800)
        )
        XCTAssertLessThan(controller.windowLevel.rawValue, NSWindow.Level.normal.rawValue)
    }

    func testMenuBarPopoverListsActiveWidgetsAndTogglesVisibility() {
        host.state = WidgetStateResponse(
            widgets: [
                "getting-started-index-jsx": WidgetDescriptor(id: "getting-started-index-jsx", filePath: "getting-started/index.jsx", mtime: "0"),
                "digital-clock-index-jsx": WidgetDescriptor(id: "digital-clock-index-jsx", filePath: "digital-clock/index.jsx", mtime: "0"),
            ],
            settings: [
                "getting-started-index-jsx": WidgetSettings(hidden: true),
                "digital-clock-index-jsx": WidgetSettings(hidden: false),
            ],
            screens: [1]
        )
        let popover = MenuBarPopoverModel(host: host)
        popover.refresh()
        XCTAssertEqual(popover.activeWidgets.map(\.title), ["Digital Clock", "Getting Started"])
        XCTAssertEqual(popover.activeWidgets.map(\.visible), [true, false])

        popover.toggleWidgetVisibility("getting-started-index-jsx")
        XCTAssertEqual(popover.activeWidgets.first(where: { $0.id == "getting-started-index-jsx" })?.visible, true)
    }
}
