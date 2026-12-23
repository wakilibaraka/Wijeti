import CoreGraphics
import XCTest
@testable import WijetiCore

final class WidgetArrangementUndoTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-arrange-undo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    func testRestoreReturnsWidgetToPreArrangeGeometry() {
        let displayFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let original = WidgetGeometry(frame: CGRect(x: 24, y: 48, width: 240, height: 120))
        let moved = WidgetGeometry(frame: CGRect(x: 600, y: 200, width: 240, height: 120))
        let store = WidgetLayoutStore(url: scratch.appendingPathComponent("layout.json"))
        store.set(original, for: "weather", display: "display-1", displayFrame: displayFrame)

        let undo = WidgetArrangementUndo(entries: [
            .init(
                widgetID: "weather", display: "display-1", displayFrame: displayFrame,
                geometry: store.document.displays["display-1"]?.widgets["weather"]
            ),
        ])
        store.set(moved, for: "weather", display: "display-1", displayFrame: displayFrame)
        XCTAssertEqual(store.geometry(for: "weather", display: "display-1"), moved)

        XCTAssertTrue(store.restore(undo))
        XCTAssertEqual(store.geometry(for: "weather", display: "display-1"), original)
    }

    func testRestoreRemovesGeometryThatDidNotExistBeforeArrange() {
        let displayFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let moved = WidgetGeometry(frame: CGRect(x: 600, y: 200, width: 240, height: 120))
        let store = WidgetLayoutStore(url: scratch.appendingPathComponent("layout.json"))
        let undo = WidgetArrangementUndo(entries: [
            .init(widgetID: "calendar", display: "display-1", displayFrame: displayFrame, geometry: nil),
        ])
        store.set(moved, for: "calendar", display: "display-1", displayFrame: displayFrame)

        XCTAssertTrue(store.restore(undo))
        XCTAssertNil(store.document.displays["display-1"]?.widgets["calendar"])
    }
}
