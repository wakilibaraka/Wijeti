import XCTest
@testable import WijetiCore

final class ThemeBundleTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-theme-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func manifest(widgets: [String] = ["WeatherNow.widget"]) -> ThemeBundleManifest {
        ThemeBundleManifest(
            name: "Alpine Desk",
            author: "Baraka",
            widgets: widgets,
            scenes: [WholeMacScenePreset(
                id: "alpine-desk",
                name: "Alpine Desk",
                packId: "fuji-express-depth"
            )]
        )
    }

    func testValidationRejectsEmptyNameNoScenesNewerVersionAndUnsafeFolders() {
        XCTAssertThrowsError(try ThemeBundle.validate(ThemeBundleManifest(name: "  ", scenes: manifest().scenes))) {
            XCTAssertEqual($0 as? ThemeBundleError, .emptyName)
        }
        XCTAssertThrowsError(try ThemeBundle.validate(ThemeBundleManifest(name: "X"))) {
            XCTAssertEqual($0 as? ThemeBundleError, .noScenes)
        }
        var future = manifest()
        future.version = ThemeBundleManifest.currentVersion + 1
        XCTAssertThrowsError(try ThemeBundle.validate(future)) {
            XCTAssertEqual($0 as? ThemeBundleError, .unsupportedVersion(future.version))
        }
        for folder in ["../escape", "a/b", "/absolute", ""] {
            XCTAssertThrowsError(try ThemeBundle.validate(manifest(widgets: [folder]))) {
                XCTAssertEqual($0 as? ThemeBundleError, .unsafeWidgetFolder(folder))
            }
        }
    }

    func testWriteReadsBackManifestAndCopiesWidgets() throws {
        let widgetDirectory = scratch.appendingPathComponent("widgets")
        let widget = widgetDirectory.appendingPathComponent("WeatherNow.widget")
        try FileManager.default.createDirectory(at: widget, withIntermediateDirectories: true)
        try "// widget".write(to: widget.appendingPathComponent("index.jsx"), atomically: true, encoding: .utf8)

        let bundle = scratch.appendingPathComponent("bundle")
        try ThemeBundle.write(manifest(), widgetsFrom: widgetDirectory, to: bundle)

        XCTAssertTrue(FileManager.default.fileExists(
            atPath: bundle.appendingPathComponent("WeatherNow.widget/index.jsx").path
        ))
        let read = try ThemeBundle.readManifest(from: bundle)
        XCTAssertEqual(read.name, "Alpine Desk")
        XCTAssertEqual(read.scenes.first?.id, "alpine-desk")
    }

    func testMissingManifestIsReported() throws {
        XCTAssertThrowsError(try ThemeBundle.readManifest(from: scratch)) {
            XCTAssertEqual($0 as? ThemeBundleError, .missingManifest)
        }
    }

    /// The one-file form: write, zip, unzip with the importer's own extractor, read back.
    func testArchiveRoundTripThroughWidgetArchive() throws {
        let bundle = scratch.appendingPathComponent("bundle")
        try ThemeBundle.write(manifest(widgets: []), widgetsFrom: nil, to: bundle)
        let zip = scratch.appendingPathComponent("Alpine.wijeti")
        try ThemeBundleArchiver().archive(directory: bundle, to: zip)
        XCTAssertTrue(FileManager.default.fileExists(atPath: zip.path))

        let unpacked = scratch.appendingPathComponent("unpacked")
        _ = try WidgetArchive().extract(zip, into: unpacked)
        let read = try ThemeBundle.readManifest(from: unpacked)
        XCTAssertEqual(read.scenes.count, 1)
        XCTAssertEqual(read.author, "Baraka")
    }

    func testURLRouterRoundTripsTheNewActions() {
        for action: WijetiAction in [
            .scene(id: "midnight-focus"),
            .calm(true),
            .calm(false),
            .playback(.pause),
            .playback(.next),
            .playback(.previous),
        ] {
            let url = WijetiURLRouter.url(for: action)
            XCTAssertEqual(WijetiURLRouter.action(from: url), action, "for \(url)")
        }
        XCTAssertNil(WijetiURLRouter.action(from: URL(string: "wijeti://scene")!))
        XCTAssertNil(WijetiURLRouter.action(from: URL(string: "wijeti://calm/maybe")!))
        XCTAssertNil(WijetiURLRouter.action(from: URL(string: "wijeti://playback/stop")!))
        XCTAssertNil(WijetiURLRouter.action(from: URL(string: "https://example.com")!))
    }
}
