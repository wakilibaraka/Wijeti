import AppKit
import SwiftUI
import XCTest
@testable import WijetiCore
@testable import WijetiMacOS

/// Reference snapshots of the composed Vinyl stage.
///
/// The scene is drawn at a fixed date, so the look is the same on every run. The paused pictures
/// show the arm parked, the platter still and the glow resting at phase 0. The playing picture
/// shows the platter already turning, the arm on the groove and artwork on the label and sleeve.
/// Any change to the warm grade, the deck, the shadow, the sleeve or the plaque shows up as a
/// difference from the stored reference picture.
///
/// To accept a deliberate look change, run with `VINYL_RECORD_SNAPSHOT=1` once and review the new
/// pictures in `Tests/WijetiMacOSTests/Fixtures/`.
@MainActor
final class VinylSnapshotTests: XCTestCase {
    private static let size = CGSize(width: 640, height: 360)
    private static let frozenDate = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private var fixturesDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
    }

    // MARK: Snapshots

    func testPausedAfterHoursWithNoArtwork() throws {
        try assertSnapshot(
            named: "vinyl-after-hours",
            variant: .afterHours,
            track: Self.pausedTrack,
            artwork: nil,
            minBrightness: 20
        )
    }

    func testPausedListeningRoomWithNoArtwork() throws {
        try assertSnapshot(
            named: "vinyl-listening-room",
            variant: .listeningRoom,
            track: Self.pausedTrack,
            artwork: nil,
            minBrightness: 20
        )
    }

    func testTurntableOnlyOverATransparentDesktop() throws {
        try assertSnapshot(
            named: "vinyl-turntable-only",
            variant: .turntableOnly,
            track: Self.pausedTrack,
            artwork: nil,
            minBrightness: 8
        )
    }

    func testPlayingAfterHoursWithArtwork() throws {
        let playing = NowPlayingRichTrack(
            snapshot: NowPlayingSnapshot(
                title: "Night Drive",
                artist: "The Testers",
                album: "Reference",
                isPlaying: true,
                elapsed: 62,
                duration: 240
            ),
            artworkData: nil
        )
        try assertSnapshot(
            named: "vinyl-after-hours-playing",
            variant: .afterHours,
            track: playing,
            artwork: Self.testArtwork(),
            minBrightness: 20
        )
    }

    // MARK: Comparison

    private func assertSnapshot(
        named name: String,
        variant: VinylSceneVariant,
        track: NowPlayingRichTrack,
        artwork: NSImage?,
        minBrightness: Double,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let image = try renderStage(variant: variant, track: track, artwork: artwork)
        let url = fixturesDirectory.appendingPathComponent("\(name).png")
        if ProcessInfo.processInfo.environment["VINYL_RECORD_SNAPSHOT"] == "1" {
            try FileManager.default.createDirectory(at: fixturesDirectory, withIntermediateDirectories: true)
            let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            try data.write(to: url)
        }
        let referenceData = try Data(contentsOf: url)
        let reference = try XCTUnwrap(NSBitmapImageRep(data: referenceData), "reference must be a PNG")

        let current = try rgba(image)
        let stored = try rgba(reference)
        XCTAssertEqual(current.width, stored.width, file: file, line: line)
        XCTAssertEqual(current.height, stored.height, file: file, line: line)
        XCTAssertEqual(current.pixels.count, stored.pixels.count, file: file, line: line)

        // The picture must not be blank: a failed render would match a blank reference.
        XCTAssertGreaterThan(current.meanBrightness, minBrightness, "the rendered scene is blank", file: file, line: line)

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

        // Small tolerance: drawing from run to run can differ by a shade, and fonts or the GPU
        // can differ a little between machines, but a look change moves the average colour.
        XCTAssertLessThan(meanDifference, 4.0, "average colour moved by \(meanDifference)/255", file: file, line: line)
        XCTAssertLessThan(changedFraction, 0.06, "\(changedFraction * 100)% of pixels changed by more than 24/255", file: file, line: line)
    }

    // MARK: Fixtures

    private static let pausedTrack = NowPlayingRichTrack(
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

    /// A stand-in album cover drawn in code: warm bands, a dark disc and a light ring. It is not
    /// a picture file, so the test needs no binary artwork of its own and every run draws the same.
    private static func testArtwork() -> NSImage {
        let size = NSSize(width: 256, height: 256)
        let image = NSImage(size: size, flipped: false) { rect in
            let colours: [(NSColor, NSColor)] = [
                (NSColor(calibratedRed: 0.86, green: 0.42, blue: 0.20, alpha: 1), NSColor(calibratedRed: 0.42, green: 0.16, blue: 0.10, alpha: 1)),
                (NSColor(calibratedRed: 0.18, green: 0.34, blue: 0.46, alpha: 1), NSColor(calibratedRed: 0.06, green: 0.12, blue: 0.20, alpha: 1)),
                (NSColor(calibratedRed: 0.90, green: 0.72, blue: 0.34, alpha: 1), NSColor(calibratedRed: 0.56, green: 0.34, blue: 0.12, alpha: 1)),
                (NSColor(calibratedRed: 0.52, green: 0.20, blue: 0.34, alpha: 1), NSColor(calibratedRed: 0.20, green: 0.06, blue: 0.14, alpha: 1)),
            ]
            let bandHeight = rect.height / CGFloat(colours.count)
            for (index, pair) in colours.enumerated() {
                let band = NSRect(x: 0, y: CGFloat(index) * bandHeight, width: rect.width, height: bandHeight)
                NSGradient(starting: pair.0, ending: pair.1)?.draw(in: band, angle: 20)
            }
            NSColor(calibratedWhite: 0.06, alpha: 0.92).setFill()
            NSBezierPath(ovalIn: NSRect(x: 64, y: 64, width: 128, height: 128)).fill()
            NSColor(calibratedWhite: 0.95, alpha: 0.85).setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: 84, y: 84, width: 88, height: 88))
            ring.lineWidth = 5
            ring.stroke()
            NSColor(calibratedWhite: 0.96, alpha: 0.9).setFill()
            NSBezierPath(ovalIn: NSRect(x: 118, y: 118, width: 20, height: 20)).fill()
            return true
        }
        return image
    }

    // MARK: Render helpers

    private func renderStage(
        variant: VinylSceneVariant,
        track: NowPlayingRichTrack,
        artwork: NSImage?
    ) throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let date = Self.frozenDate
        let view = VinylStageView(
            config: VinylSceneConfig(variant: variant),
            track: track,
            artwork: artwork,
            sampledAt: date,
            animating: track.snapshot.isPlaying,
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
