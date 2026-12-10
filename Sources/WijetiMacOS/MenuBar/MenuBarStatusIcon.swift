import AppKit
import WijetiCore

/// Draws the menu-bar status item: a phase glyph with a small status dot.
///
/// The glyph is drawn in `labelColor` so it follows the menu bar's appearance, and the dot keeps
/// its own colour. The image is deliberately **not** a template: a template image would tint the
/// dot too, and the whole point of the dot is the status colour. The controller rebuilds the image
/// when the app appearance changes so the glyph does not stay stale.
enum MenuBarStatusIcon {
    static let size = NSSize(width: 18, height: 18)
    static let dotDiameter: CGFloat = 5

    static func dotColor(for tone: MenuBarDotTone) -> NSColor {
        switch tone {
        case .playing:
            return NSColor(srgbRed: 0.220, green: 0.741, blue: 0.973, alpha: 1)
        case .guarded:
            return NSColor(srgbRed: 0.961, green: 0.620, blue: 0.043, alpha: 1)
        case .calm:
            return NSColor(srgbRed: 0.392, green: 0.455, blue: 0.545, alpha: 1)
        }
    }

    /// Composite glyph + dot. `symbolName == nil` means the monochrome Wijeti mark (minimal mode).
    ///
    /// When `artwork` is present it replaces the glyph and the dot: the cover is the status.
    static func image(symbolName: String?, tone: MenuBarDotTone, artwork: NSImage? = nil) -> NSImage {
        if let artwork, artwork.size.width > 0, artwork.size.height > 0 {
            return artworkImage(artwork)
        }
        guard let symbolName else { return mark(template: true) }
        let image = NSImage(size: size)
        image.lockFocus()
        draw(symbol: symbolName)
        drawDot(tone: tone)
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    /// A square crop of the cover, rounded and outlined so it reads on a light menu bar.
    private static func artworkImage(_ artwork: NSImage) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = NSRect(x: 1, y: 1, width: 16, height: 16)
        let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let source = artwork.size
        let side = min(source.width, source.height)
        let crop = NSRect(
            x: (source.width - side) / 2,
            y: (source.height - side) / 2,
            width: side,
            height: side
        )
        artwork.draw(in: rect, from: crop, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        // Half-pixel inset keeps the 1 pt border crisp on Retina displays.
        let border = NSBezierPath(
            roundedRect: rect.insetBy(dx: 0.5, dy: 0.5),
            xRadius: 3.5,
            yRadius: 3.5
        )
        NSColor.labelColor.withAlphaComponent(0.45).setStroke()
        border.lineWidth = 1
        border.stroke()
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    /// The hand-drawn mark, used for minimal mode and as a fallback when a symbol is missing.
    static func mark(template: Bool) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        let stroke = template ? NSColor.black : NSColor.labelColor
        stroke.setStroke()
        let rect = NSRect(x: 2.5, y: 2.5, width: 13, height: 13)
        let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        path.lineWidth = 1.6
        path.stroke()
        path.move(to: NSPoint(x: 6, y: 10))
        path.line(to: NSPoint(x: 12, y: 10))
        path.move(to: NSPoint(x: 6, y: 7.5))
        path.line(to: NSPoint(x: 12, y: 7.5))
        path.stroke()
        image.unlockFocus()
        image.isTemplate = template
        return image
    }

    private static func draw(symbol name: String) {
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor.labelColor]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return }
        symbol.draw(
            in: NSRect(x: 0, y: 3, width: 14, height: 14),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
    }

    private static func drawDot(tone: MenuBarDotTone) {
        let dot = NSRect(x: 12.4, y: 0.8, width: dotDiameter, height: dotDiameter)
        let path = NSBezierPath(ovalIn: dot)
        dotColor(for: tone).setFill()
        path.fill()
        // A hairline keeps the dot legible against a light or busy menu bar.
        NSColor.labelColor.withAlphaComponent(0.35).setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}
