import AppKit
import XCTest
@testable import WijetiMacOS

/// Renders every adaptive status-item state to pixels, so a regression from "fills the menu bar"
/// to "tiny glyph" or "dark ink on a dark bar" fails a test instead of hiding in a screenshot.
///
/// Set `WIJETI_ICON_CHECK_DIR` to a directory to also write 1x/2x PNGs for a visual check.
@MainActor
final class MenuBarStatusIconRenderTests: XCTestCase {
    private struct State {
        let name: String
        let symbolName: String?
        let artwork: NSImage?
        let isTemplate: Bool
    }

    /// The adaptive priority order, plus the explicit sunrise/sunset phase symbols.
    private var states: [State] {
        [
            State(name: "music-waveform", symbolName: "waveform", artwork: nil, isTemplate: true),
            State(name: "music-artwork", symbolName: nil, artwork: sampleArtwork(), isTemplate: false),
            State(name: "guard-paused", symbolName: "pause.circle.fill", artwork: nil, isTemplate: true),
            State(name: "weather-day", symbolName: "sun.max.fill", artwork: nil, isTemplate: true),
            State(name: "weather-night", symbolName: "moon.fill", artwork: nil, isTemplate: true),
            State(name: "sunrise", symbolName: "sunrise.fill", artwork: nil, isTemplate: true),
            State(name: "sunset", symbolName: "sunset.fill", artwork: nil, isTemplate: true),
            State(name: "idle-mark", symbolName: nil, artwork: nil, isTemplate: true),
        ]
    }

    func testTemplateStatesFillTheCanvasAndArtworkIsBordered() throws {
        let output = ProcessInfo.processInfo.environment["WIJETI_ICON_CHECK_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let output {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        }

        let canvas = MenuBarStatusIcon.size.width
        for state in states {
            let image = MenuBarStatusIcon.image(symbolName: state.symbolName, artwork: state.artwork)
            XCTAssertEqual(image.size, MenuBarStatusIcon.size, "\(state.name) canvas")
            XCTAssertEqual(image.isTemplate, state.isTemplate, "\(state.name) template flag")

            if state.isTemplate {
                // Both backing scales matter: a 1x menu bar must not round the ink below 18 pt.
                for scale: CGFloat in [1, 2] {
                    let box = try alphaBounds(image, scale: scale)
                    let inkHeight = box.height / scale
                    let inkWidth = box.width / scale
                    print(
                        "icon-check \(state.name) @\(Int(scale))x: ink \(String(format: "%.1f", inkWidth))x"
                            + "\(String(format: "%.1f", inkHeight)) pt of \(Int(canvas)) pt canvas"
                    )
                    // No corner dot and no big inset: the user's band is 18–20 pt of ink on a
                    // 22 pt bar. Keep both dimensions inside it.
                    XCTAssertGreaterThanOrEqual(
                        inkHeight, 18.0,
                        "\(state.name) is too short at \(Int(scale))x: \(box)"
                    )
                    XCTAssertLessThanOrEqual(
                        inkHeight, 20.4,
                        "\(state.name) is too tall at \(Int(scale))x: \(box)"
                    )
                    XCTAssertLessThanOrEqual(
                        max(inkWidth, inkHeight), 20.4,
                        "\(state.name) overflows the 22 pt canvas at \(Int(scale))x: \(box)"
                    )
                }
            }

            if let output {
                try writePNGs(for: image, state: state, to: output)
            }
        }
    }

    /// A 22 pt status item is drawn at 22 px at 1x and 44 px at 2x. Scan the alpha channel, not
    /// the image size, because a template image always claims the canvas even when its ink is tiny.
    private func alphaBounds(_ image: NSImage, scale: CGFloat) throws -> (width: CGFloat, height: CGFloat) {
        let rep = try makeRep(scale: scale)
        draw(image, into: rep, scale: scale, tint: nil)
        let data = try XCTUnwrap(rep.bitmapData)
        let width = rep.pixelsWide
        let height = rep.pixelsHigh
        let bytesPerRow = rep.bytesPerRow
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for y in 0..<height {
            for x in 0..<width where data[y * bytesPerRow + x * 4 + 3] > 8 {
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return (0, 0) }
        return (CGFloat(maxX - minX + 1), CGFloat(maxY - minY + 1))
    }

    private func writePNGs(for image: NSImage, state: State, to directory: URL) throws {
        for scale: CGFloat in [1, 2] {
            // The raw image on transparent, exactly what the status item receives.
            let raw = try makeRep(scale: scale)
            draw(image, into: raw, scale: scale, tint: nil)
            try png(raw).write(to: directory.appendingPathComponent("\(state.name)-\(Int(scale))x.png"))

            // A menu-bar preview: template ink flips to white on the dark bar, as macOS does.
            let light = try makeRep(scale: scale)
            draw(image, into: light, scale: scale, tint: .black, background: NSColor(white: 0.95, alpha: 1))
            try png(light).write(to: directory.appendingPathComponent("\(state.name)-light-\(Int(scale))x.png"))

            let dark = try makeRep(scale: scale)
            draw(image, into: dark, scale: scale, tint: .white, background: NSColor(white: 0.11, alpha: 1))
            try png(dark).write(to: directory.appendingPathComponent("\(state.name)-dark-\(Int(scale))x.png"))
        }
    }

    private func makeRep(scale: CGFloat) throws -> NSBitmapImageRep {
        let pixels = Int(MenuBarStatusIcon.size.width * scale)
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        rep.size = MenuBarStatusIcon.size
        return rep
    }

    private func draw(
        _ image: NSImage,
        into rep: NSBitmapImageRep,
        scale: CGFloat,
        tint: NSColor?,
        background: NSColor? = nil
    ) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        let rect = NSRect(origin: .zero, size: MenuBarStatusIcon.size)
        NSColor.clear.setFill()
        rect.fill()
        if let background {
            background.setFill()
            rect.fill()
        }
        if let tint, image.isTemplate {
            // Tint in a separate transparent image. `sourceIn` on the preview context would
            // also replace the opaque menu-bar background.
            let tinted = NSImage(size: MenuBarStatusIcon.size)
            tinted.lockFocus()
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            tint.setFill()
            rect.fill(using: .sourceIn)
            tinted.unlockFocus()
            tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        } else {
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func png(_ rep: NSBitmapImageRep) throws -> Data {
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func sampleArtwork() -> NSImage {
        let image = NSImage(size: NSSize(width: 128, height: 128))
        image.lockFocus()
        let colors = [
            NSColor(red: 0.10, green: 0.45, blue: 0.85, alpha: 1),
            NSColor(red: 0.92, green: 0.33, blue: 0.45, alpha: 1),
        ]
        NSGradient(colors: colors)?.draw(in: NSRect(x: 0, y: 0, width: 128, height: 128), angle: 45)
        NSColor.white.withAlphaComponent(0.9).setFill()
        NSBezierPath(ovalIn: NSRect(x: 40, y: 40, width: 48, height: 48)).fill()
        image.unlockFocus()
        return image
    }
}
