import AppKit
import XCTest

@testable import WijetiCore
@testable import WijetiMacOS

@MainActor
final class DesktopPictureAndEditorTests: XCTestCase {
    private var scratch: URL!
    private var host: HostApp!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-phase5-tests-\(UUID().uuidString)", isDirectory: true)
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
        host.stop()
        host = nil
        try? FileManager.default.removeItem(at: scratch)
    }

    func testAddFeedMultipliesMinutesToSecondsAndRejectsHostlessOrInsecureURLs() {
        let model = DesktopPictureModel(host: host)

        model.addFeed(title: "No Host", urlString: "https://", durationMinutes: "2")
        XCTAssertTrue(model.video.feeds.isEmpty)

        model.addFeed(title: "HTTP Feed", urlString: "http://example.com/live.m3u8", durationMinutes: "2")
        XCTAssertTrue(model.video.feeds.isEmpty)

        model.addFeed(title: "Coastline", urlString: "https://example.com/live.m3u8", durationMinutes: "2.5")
        XCTAssertEqual(model.video.feeds.count, 1)
        XCTAssertEqual(model.video.feeds.first?.duration, 150)

        model.addFeed(title: "Duplicate", urlString: "https://example.com/live.m3u8", durationMinutes: "5")
        XCTAssertEqual(model.video.feeds.count, 1)
    }

    func testEditorClickWithoutMovementDoesNotPushUndoOrNotify() throws {
        let controller = WidgetLayoutEditorController(
            displayUUID: "test-display",
            workArea: CGRect(x: 0, y: 0, width: 1000, height: 800)
        )
        let frame = CGRect(x: 100, y: 100, width: 200, height: 120)
        let geometry = WidgetGeometry(frame: frame)
        controller.setItemsForTesting([
            WidgetLayoutEditorController.Item(
                id: "clock",
                title: "Clock",
                frame: frame,
                defaultFrame: frame,
                geometry: geometry,
                isWeb: false
            )
        ])

        var changedCount = 0
        controller.onChange = { _, _ in changedCount += 1 }

        let center = CGPoint(x: frame.midX, y: 800 - frame.midY)
        let down = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: center,
            modifierFlags: [],
            timestamp: 1,
            windowNumber: controller.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))
        let up = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: center,
            modifierFlags: [],
            timestamp: 2,
            windowNumber: controller.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 0
        ))

        controller.sendMouseDownForTesting(down)
        controller.sendMouseUpForTesting(up)

        XCTAssertEqual(controller.undoCount, 0)
        XCTAssertEqual(changedCount, 0)
    }

    func testCornerResizePastBoundsClampsContentScaleToClampedFrame() throws {
        let workArea = CGRect(x: 0, y: 0, width: 510, height: 510)
        let controller = WidgetLayoutEditorController(displayUUID: "test-display", workArea: workArea)
        let startFrame = CGRect(x: 100, y: 100, width: 300, height: 300)
        controller.setItemsForTesting([
            WidgetLayoutEditorController.Item(
                id: "clock",
                title: "Clock",
                frame: startFrame,
                defaultFrame: startFrame,
                geometry: WidgetGeometry(frame: startFrame, contentScale: 1.0),
                isWeb: false
            )
        ])

        var updated: WidgetGeometry?
        controller.onChange = { _, geom in updated = geom }

        let handlePoint = CGPoint(x: startFrame.maxX, y: workArea.height - startFrame.maxY)
        let farPoint = CGPoint(x: 1200, y: workArea.height - 1200)
        let down = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: handlePoint, modifierFlags: [], timestamp: 1,
            windowNumber: controller.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        let drag = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDragged, location: farPoint, modifierFlags: [], timestamp: 2,
            windowNumber: controller.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1
        ))
        let up = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp, location: farPoint, modifierFlags: [], timestamp: 3,
            windowNumber: controller.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 0
        ))

        controller.sendMouseDownForTesting(down)
        controller.sendMouseDraggedForTesting(drag)
        controller.sendMouseUpForTesting(up)

        let geom = try XCTUnwrap(updated)
        XCTAssertGreaterThan(geom.width, startFrame.width)
        XCTAssertLessThanOrEqual(geom.width, workArea.width + 0.1)
        XCTAssertLessThan(geom.contentScale, WidgetGeometry.scaleRange.upperBound)
        XCTAssertEqual(geom.contentScale, geom.width / startFrame.width, accuracy: 0.05)
    }
}
