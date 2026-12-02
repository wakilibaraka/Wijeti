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
    static func image(symbolName: String?, tone: MenuBarDotTone) -> NSImage {
        guard let symbolName else { return mark(template: true) }
        let image = NSImage(size: size)
        image.lockFocus()
        draw(symbol: symbolName)
        drawDot(tone: tone)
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
