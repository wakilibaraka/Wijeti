import XCTest

@testable import WijetiCore
@testable import WijetiMacOS

/// Phase 1 of the redesign promised the Installed view lists newest-installed first. These pin
/// the ordering the library lists with, including the tie-break that keeps it deterministic.
@MainActor
final class LibraryRecencyTests: XCTestCase {
    private var scratch: URL!
    private var host: HostApp!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-library-recency-\(UUID().uuidString)", isDirectory: true)
        for name in ["widgets/alpha-widget", "widgets/beta-widget", "settings", "library"] {
            try FileManager.default.createDirectory(
                at: scratch.appendingPathComponent(name, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
        host = HostApp(
            platform: AppKitPlatform(serverResources: scratch),
            widgetDirectory: scratch.appendingPathComponent("widgets", isDirectory: true),
            settingsDirectory: scratch.appendingPathComponent("settings", isDirectory: true),
            port: nil,
            loginShell: false,
            pollInterval: 3600
        )
        // Two widgets installed before this launch, so neither has a recorded time.
        host.state = WidgetStateResponse(
            widgets: [
                "beta-widget-index-jsx": WidgetDescriptor(
                    id: "beta-widget-index-jsx", filePath: "beta-widget/index.jsx", mtime: "0"
                ),
                "alpha-widget-index-jsx": WidgetDescriptor(
                    id: "alpha-widget-index-jsx", filePath: "alpha-widget/index.jsx", mtime: "0"
                ),
            ],
            settings: [
                "beta-widget-index-jsx": WidgetSettings(hidden: false),
                "alpha-widget-index-jsx": WidgetSettings(hidden: false),
            ],
            screens: [1]
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func model() -> WidgetLibraryModel {
        WidgetLibraryModel(host: host, presetsDirectory: scratch.appendingPathComponent("library"))
    }

    /// Widgets with no recorded install time tie, so the list must still be deterministic —
    /// title order — rather than whatever order the server happened to report.
    func testTiesFallBackToTitleOrder() {
        let model = self.model()
        model.reload()
        XCTAssertEqual(model.recentlyInstalled.map(\.folder), ["alpha-widget", "beta-widget"])
    }

    func testNewlyInstalledWidgetMovesToTheFront() {
        let model = self.model()
        model.reload()
        let preset = Preset(
            id: "beta-widget",
            title: "Beta Widget",
            category: "Other",
            description: "Widget",
            entry: "index.jsx",
            source: "Bundled"
        )
        model.markInstalled(preset)
        XCTAssertEqual(model.recentlyInstalled.map(\.folder), ["beta-widget", "alpha-widget"])
    }
}
