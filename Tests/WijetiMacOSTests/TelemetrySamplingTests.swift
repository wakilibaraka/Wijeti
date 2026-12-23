import AppKit
import XCTest
import WijetiCore
@testable import WijetiMacOS

/// Photo caching, publish dedup and the canvas tick: the parts of the idle-cost work that need
/// a real image or a real canvas object rather than pure Core values.
final class TelemetrySamplingTests: XCTestCase {
    private func makeDirectory() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wijeti-telemetry-\\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writePNG(to url: URL, width: Int, height: Int) throws {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return XCTFail("could not create a bitmap context")
        }
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { return XCTFail("could not make an image") }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            return XCTFail("could not encode a PNG")
        }
        try png.write(to: url)
    }

    func testPhotoFrameCachesTheDirectoryListingAndDownsampledImage() throws {
        PhotoFrameProvider.invalidateCaches()
        defer { PhotoFrameProvider.invalidateCaches() }
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let firstURL = directory.appendingPathComponent("a-first.png")
        let secondURL = directory.appendingPathComponent("b-second.png")
        try writePNG(to: firstURL, width: 1200, height: 800)
        try writePNG(to: secondURL, width: 1200, height: 800)

        let first = PhotoFrameProvider.resolve(
            source: directory.path, at: Date(timeIntervalSince1970: 0), interval: 8
        )
        XCTAssertEqual(first?.path, firstURL.path)
        XCTAssertEqual(first?.caption, "a first")

        let image = PhotoFrameProvider.image(forPath: firstURL.path, maxPixelSize: CGSize(width: 64, height: 64))
        XCTAssertNotNil(image)
        if let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            XCTAssertLessThanOrEqual(max(cgImage.width, cgImage.height), 64,
                                     "the frame must draw a downsampled image, not the 12 MP source")
        } else {
            XCTFail("the cached image carried no CGImage")
        }
        let cachedImage = PhotoFrameProvider.image(
            forPath: firstURL.path, maxPixelSize: CGSize(width: 64, height: 64)
        )
        XCTAssertTrue(image === cachedImage, "a second render reuses the decoded image")

        // A new file inside the TTL does not relist the folder on every tick.
        let thirdURL = directory.appendingPathComponent("c-third.png")
        try writePNG(to: thirdURL, width: 1200, height: 800)
        let beforeInvalidate = PhotoFrameProvider.resolve(
            source: directory.path, at: Date(timeIntervalSince1970: 16), interval: 8
        )
        XCTAssertEqual(beforeInvalidate?.path, firstURL.path, "the cached two-picture list is still in use")
        PhotoFrameProvider.invalidateCaches()
        let afterInvalidate = PhotoFrameProvider.resolve(
            source: directory.path, at: Date(timeIntervalSince1970: 16), interval: 8
        )
        XCTAssertEqual(afterInvalidate?.path, thirdURL.path, "after the TTL the new picture joins the slideshow")
    }

    @MainActor
    func testClockCanvasPublishesOnMinuteChangeAndSkipsUnchangedTicks() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let controller = NativeWidgetCanvasController(
            bridge: BridgeHost(paths: BridgePaths(directory: directory))
        )
        defer { controller.stop() }
        controller.view.frame = CGRect(x: 0, y: 0, width: 900, height: 600)

        let minuteStart = floor(Date(timeIntervalSince1970: 1_700_000_040).timeIntervalSince1970 / 60) * 60
        let base = Date(timeIntervalSince1970: minuteStart + 5)
        controller.present(
            [WidgetInstance(kind: .digitalClock, sourceWidgetID: "DigitalClock.widget")],
            canvas: NativeWidgetSize(width: 900, height: 600),
            now: base
        )
        XCTAssertEqual(controller.publishCount, 1)

        controller.tick(now: base.addingTimeInterval(10))
        XCTAssertEqual(controller.publishCount, 1, "same minute and same data must not publish")

        controller.tick(now: base.addingTimeInterval(60))
        XCTAssertEqual(controller.publishCount, 2, "the minute rollover publishes the clock")
    }

    @MainActor
    func testTelemetryFreeCanvasKeepsTheTelemetryFieldsNil() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let controller = NativeWidgetCanvasController(
            bridge: BridgeHost(paths: BridgePaths(directory: directory))
        )
        defer { controller.stop() }
        controller.view.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        let now = Date(timeIntervalSince1970: 1_700_000_040)
        controller.present(
            [WidgetInstance(kind: .weather, sourceWidgetID: "WeatherNow.widget")],
            canvas: NativeWidgetSize(width: 900, height: 600),
            now: now
        )
        XCTAssertTrue(controller.summary.contains("cpu=nil"), controller.summary)
    }
}
