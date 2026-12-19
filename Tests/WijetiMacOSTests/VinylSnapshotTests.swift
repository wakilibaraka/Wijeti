import AppKit
import SwiftUI
import XCTest
@testable import WijetiCore
@testable import WijetiMacOS

/// Reference snapshot of the composed Vinyl stage.
///
/// The scene is drawn at a fixed date with playback paused, so the arm is parked, the platter is
/// still and the glow rests at phase 0. Any change to the warm grade, the deck, the shadow, the
/// sleeve or the plaque shows up as a difference from the stored reference picture.
///
/// To accept a deliberate look change, run with `VINYL_RECORD_SNAPSHOT=1` once and review the new
/// picture in `Tests/WijetiMacOSTests/Fixtures/`.
@MainActor
final class VinylSnapshotTests: XCTestCase {
    private static let size = CGSize(width: 640, height: 360)
    private static let frozenDate = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private var fixtureURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/vinyl-after-hours.png")
    }

    func testThePausedAfterHoursStageMatchesItsReferencePicture() throws {
        let image = try renderStage()
        if ProcessInfo.processInfo.environment["VINYL_RECORD_SNAPSHOT"] == "1" {
            try FileManager.default.createDirectory(
                at: fixtureURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            try data.write(to: fixtureURL)
        }
        let referenceData = try Data(contentsOf: fixtureURL)
        let reference = try XCTUnwrap(NSBitmapImageRep(data: referenceData), "reference must be a PNG")

        let current = try rgba(image)
        let stored = try rgba(reference)
        XCTAssertEqual(current.width, stored.width)
        XCTAssertEqual(current.height, stored.height)
        XCTAssertEqual(current.pixels.count, stored.pixels.count)

        // The picture must not be blank: a failed render would match a blank reference.
        XCTAssertGreaterThan(current.meanBrightness, 20, "the rendered scene is blank")

        var totalDifference = 0
        var changedPixels = 0
        let pixelCount = current.width * current.height
        for index in 0..<pixelCount {
            var pixelChanged = false
            for channel in 0..<3 {
                let difference = abs(
                    Int(current.pixels[index * 4 + channel]) - Int(stored.pixels[index * 4 + channel])
                )
                totalDifference += difference
                if difference > 24 { pixelChanged = true }
            }
            if pixelChanged { changedPixels += 1 }
        }
        let meanDifference = Double(totalDifference) / Double(pixelCount * 3)
        let changedFraction = Double(changedPixels) / Double(pixelCount)

        // Small tolerance: drawing from run to run can differ by a shade, but a look change is
        // visible as a real shift in the average.
        XCTAssertLessThan(meanDifference, 4.0, "average colour moved by \(meanDifference)/255")
        XCTAssertLessThan(changedFraction, 0.06, "\(changedFraction * 100)% of pixels changed by more than 24/255")
    }

    // MARK: Render helpers

    private func renderStage() throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let date = Self.frozenDate
        let track = NowPlayingRichTrack(
            snapshot: NowPlayingSnapshot(
                title: "Night Drive",
                artist: "The Testers",
                album: "Reference",
                isPlaying: false,
                elapsed: 62,
                duration: 240
            ),
            artworkData: nil
        )
        let view = VinylStageView(
            config: VinylSceneConfig(variant: .afterHours),
            track: track,
            artwork: nil,
            sampledAt: date,
            animating: false,
            frozenAt: date
        )
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: Self.size)
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: Self.size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))

        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    private struct RGBA {
        let width: Int
        let height: Int
        /// Four bytes per pixel (RGBA), row-major from the top.
        let pixels: [UInt8]
        let meanBrightness: Double
    }

    private func rgba(_ rep: NSBitmapImageRep) throws -> RGBA {
        let image = try XCTUnwrap(rep.cgImage)
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixelCount = width * height
        var brightness = 0
        for index in 0..<pixelCount {
            brightness += Int(bytes[index * 4]) + Int(bytes[index * 4 + 1]) + Int(bytes[index * 4 + 2])
        }
        let mean = Double(brightness) / Double(pixelCount * 3)
        return RGBA(width: width, height: height, pixels: bytes, meanBrightness: mean)
    }
}
