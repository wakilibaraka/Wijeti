import Foundation
import XCTest
@testable import WijetiCore

/// The "Edit Code" action is only useful if it can find the file the user actually wants to edit:
/// a shipped `index.jsx`, an imported `clock.coffee`, or a hand-written single page.
final class WidgetSourceFileTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wijeti-source-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ name: String, in folder: URL? = nil) throws {
        let dir = folder ?? root!
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "// widget".write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    func testPrefersTheImporterEntryOrder() throws {
        try write("index.coffee")
        try write("index.jsx")
        let entry = try XCTUnwrap(WidgetSourceFile.entry(in: root))
        XCTAssertEqual(entry.lastPathComponent, "index.jsx")
    }

    func testFallsBackToCoffeeWhenThatIsWhatTheWidgetUses() throws {
        try write("index.coffee")
        XCTAssertEqual(WidgetSourceFile.entry(in: root)?.lastPathComponent, "index.coffee")
    }

    func testFallsBackToTheOnlyCodeFileInTheFolder() throws {
        try write("clock.coffee")
        try write("README.md")
        XCTAssertEqual(WidgetSourceFile.entry(in: root)?.lastPathComponent, "clock.coffee")
    }

    func testHTMLWidgetIsEditable() throws {
        try write("index.html")
        let entry = try XCTUnwrap(WidgetSourceFile.entry(in: root))
        XCTAssertEqual(entry.lastPathComponent, "index.html")
        XCTAssertTrue(WidgetSourceFile.isEditable(entry))
    }

    func testAFolderWithNoSourceHasNoEntry() throws {
        try write("README.md")
        XCTAssertNil(WidgetSourceFile.entry(in: root))
    }

    func testOnlyCodeFilesAreEditable() {
        XCTAssertTrue(WidgetSourceFile.isEditable(URL(fileURLWithPath: "/x/W.jsx")))
        XCTAssertTrue(WidgetSourceFile.isEditable(URL(fileURLWithPath: "/x/W.COFFEE")))
        XCTAssertTrue(WidgetSourceFile.isEditable(URL(fileURLWithPath: "/x/W.htm")))
        XCTAssertFalse(WidgetSourceFile.isEditable(URL(fileURLWithPath: "/x/W.png")))
    }
}
