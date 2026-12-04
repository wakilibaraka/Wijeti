import Foundation
import XCTest
@testable import WijetiCore

/// The drop path is only trustworthy if every shape a user can drop ends up as a folder the
/// server loads, and every bad file is refused with a reason instead of a half-install.
final class WidgetImportFormatTests: XCTestCase {
    private var root: URL!
    private var widgets: URL!
    private var importer: WidgetImporter!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wijeti-import-\(UUID().uuidString)", isDirectory: true)
        widgets = root.appendingPathComponent("widgets", isDirectory: true)
        try FileManager.default.createDirectory(at: widgets, withIntermediateDirectories: true)
        importer = WidgetImporter(widgetDirectory: widgets)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func source(_ name: String, contents: String = "export const render = () => <div/>;") throws -> URL {
        let directory = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func folder(_ name: String) throws -> URL {
        let url = widgets.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func zip(folder url: URL) throws -> URL {
        let archive = root.appendingPathComponent("\(url.lastPathComponent).zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-q", "-r", archive.path, url.lastPathComponent]
        process.currentDirectoryURL = url.deletingLastPathComponent()
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "zip failed")
        return archive
    }

    // MARK: - Plain source files

    func testPlainJSXIsInstalledWithAManifest() throws {
        let result = try importer.importWidgets(at: [try source("hello.jsx")])
        XCTAssertEqual(result.failures, [])
        XCTAssertFalse(result.installed.isEmpty)
        let installed = try folder("hello.jsx")
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.appendingPathComponent("hello.jsx").path))
        XCTAssertEqual(WidgetImporter.manifestEntry(in: installed), "hello.jsx")
        XCTAssertEqual(WidgetSourceFile.entry(in: installed)?.lastPathComponent, "hello.jsx")
    }

    func testPlainCoffeeIsInstalled() throws {
        let result = try importer.importWidgets(at: [try source("clock.coffee")])
        XCTAssertEqual(result.failures, [])
        let installed = try folder("clock.coffee")
        XCTAssertEqual(WidgetImporter.entryFile(in: installed), "clock.coffee")
        XCTAssertEqual(WidgetSourceFile.entry(in: installed)?.lastPathComponent, "clock.coffee")
    }

    func testPlainJSIsInstalled() throws {
        let result = try importer.importWidgets(at: [try source("ticker.js")])
        XCTAssertFalse(result.installed.isEmpty)
        XCTAssertEqual(WidgetImporter.entryFile(in: try folder("ticker.js")), "ticker.js")
    }

    // MARK: - Pages and text

    func testHTMLIsWrappedAndKeepsTheOriginalPage() throws {
        let html = try source("sunset.html", contents: "<html><body><button>Tap</button></body></html>")
        let result = try importer.importWidgets(at: [html])
        XCTAssertEqual(result.failures, [])
        let installed = try folder("sunset.widget")
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.appendingPathComponent("index.jsx").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.appendingPathComponent("page.html").path))
        let wrapper = try String(contentsOf: installed.appendingPathComponent("index.jsx"), encoding: .utf8)
        XCTAssertTrue(wrapper.contains("iframe"))
        XCTAssertTrue(wrapper.contains("/sunset.widget/page.html"))
        XCTAssertTrue(wrapper.contains("sandbox=\"allow-scripts\""))
        let editable = try XCTUnwrap(WidgetSourceFile.entry(in: installed))
        XCTAssertEqual(editable.lastPathComponent, "page.html")
        XCTAssertEqual(try String(contentsOf: editable, encoding: .utf8), try String(contentsOf: html, encoding: .utf8))
    }

    func testMarkdownIsWrappedAsText() throws {
        let markdown = try source("notes.md", contents: "# Notes\n- <b>not bold</b>")
        let result = try importer.importWidgets(at: [markdown])
        XCTAssertEqual(result.failures, [])
        let installed = try folder("notes.widget")
        let wrapper = try String(contentsOf: installed.appendingPathComponent("index.jsx"), encoding: .utf8)
        XCTAssertTrue(wrapper.contains("# Notes"))
        XCTAssertTrue(wrapper.contains("&lt;b&gt;"), "text must be escaped, not injected as markup")
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.appendingPathComponent("page.md").path))
    }

    func testPlainTextIsInstalled() throws {
        let text = try source("readme.txt", contents: "Hello")
        let result = try importer.importWidgets(at: [text])
        XCTAssertEqual(result.failures, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: try folder("readme.widget").appendingPathComponent("index.jsx").path))
    }

    // MARK: - Folders and manifests

    func testManifestEntryWinsOverIndexConvention() throws {
        let directory = try folder("community.widget")
        try "export const render = () => <div/>;".write(
            to: directory.appendingPathComponent("custom.coffee"), atomically: true, encoding: .utf8
        )
        try #"{"title":"Community","entry":"custom.coffee"}"#.write(
            to: directory.appendingPathComponent("widget.json"), atomically: true, encoding: .utf8
        )
        XCTAssertEqual(WidgetImporter.entryFile(in: directory), "custom.coffee")
        XCTAssertEqual(WidgetSourceFile.entry(in: directory)?.lastPathComponent, "custom.coffee")
    }

    func testAStandaloneManifestIsRejectedWithAnExplanation() throws {
        let manifest = try source("mywidget.json", contents: #"{"entry":"index.jsx"}"#)
        let result = try importer.importWidgets(at: [manifest])
        XCTAssertEqual(result.installed, [])
        XCTAssertTrue(result.failures.first?.reason.contains("manifest on its own") == true)
    }

    func testANonWidgetFileIsRejected() throws {
        let png = try source("photo.png", contents: "not really a png")
        let result = try importer.importWidgets(at: [png])
        XCTAssertTrue(result.installed.isEmpty)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertTrue(result.failures[0].reason.contains("no index.jsx"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: widgets.path), [])
    }

    func testAnExistingWidgetIsSkippedNotOverwritten() throws {
        let installed = try folder("hello.jsx")
        try "// mine".write(to: installed.appendingPathComponent("hello.jsx"), atomically: true, encoding: .utf8)
        let result = try importer.importWidgets(at: [try source("hello.jsx", contents: "// theirs")])
        XCTAssertEqual(result.skipped, ["hello.jsx"])
        let kept = try String(contentsOf: installed.appendingPathComponent("hello.jsx"), encoding: .utf8)
        XCTAssertEqual(kept, "// mine")
    }

    // MARK: - Zip

    func testZipBundleIsExtractedAndInstalled() throws {
        let bundle = try folder("zipdemo.widget")
        try "export const render = () => <div/>;".write(
            to: bundle.appendingPathComponent("index.jsx"), atomically: true, encoding: .utf8
        )
        let archive = try zip(folder: bundle)
        try FileManager.default.removeItem(at: bundle)

        let result = try importer.importWidgets(at: [archive])
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.installedFolders, ["zipdemo.widget"])
        XCTAssertEqual(WidgetImporter.entryFile(in: try folder("zipdemo.widget")), "index.jsx")
    }

    func testZipWithLooseSourceFileIsInstalled() throws {
        let staging = root.appendingPathComponent("loosepack", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try "export const render = () => <div/>;".write(
            to: staging.appendingPathComponent("loose.jsx"), atomically: true, encoding: .utf8
        )
        let archive = try zip(folder: staging)
        let result = try importer.importWidgets(at: [archive])
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(WidgetImporter.entryFile(in: try folder("loosepack")), "loose.jsx")
    }

    func testNotAZipIsRejectedAndInstallsNothing() throws {
        let fake = try source("broken.zip", contents: "this is not a zip")
        let result = try importer.importWidgets(at: [fake])
        XCTAssertTrue(result.installed.isEmpty)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertFalse(result.failures[0].reason.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: widgets.path), [])
    }

    func testZipWithPathTraversalIsRejectedBeforeExtraction() throws {
        let archive = root.appendingPathComponent("evil.zip")
        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        python.arguments = ["-c", """
        import zipfile
        z = zipfile.ZipFile(r'\(archive.path)', 'w')
        z.writestr('../escape.jsx', 'bad')
        z.close()
        """]
        try python.run()
        python.waitUntilExit()
        try XCTSkipIf(python.terminationStatus != 0, "python3 unavailable")
        let result = try importer.importWidgets(at: [archive])
        XCTAssertTrue(result.installed.isEmpty)
        XCTAssertTrue(result.failures.first?.reason.lowercased().contains("unsafe path") == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("escape.jsx").path))
    }

    // MARK: - Detection

    func testCanImportCoversEveryDroppableShape() throws {
        for name in ["a.jsx", "a.coffee", "a.js", "a.html", "a.md", "a.txt", "a.zip"] {
            XCTAssertTrue(importer.canImport(try source(name)), name)
        }
        XCTAssertFalse(importer.canImport(try source("a.png")))
        let folderURL = try folder("some.widget")
        try "export const render = () => <div/>;".write(
            to: folderURL.appendingPathComponent("index.jsx"), atomically: true, encoding: .utf8
        )
        XCTAssertTrue(importer.canImport(folderURL))
        XCTAssertFalse(importer.canImport(try folder("empty.widget")))
    }
}
