import AppKit
import WijetiCore

/// Draws the menu-bar status item.
///
/// Phase and Wijeti marks are **template** images, so macOS flips them white on a dark menu bar
/// and black on a light one. Album artwork stays a colour image with its own hairline border.
/// The glyph fills the status item instead of sitting inside a small inset box.
enum MenuBarStatusIcon {
    /// The status item is 22 pt tall. Drawing on a 22 pt canvas lets a bold symbol put 18–19 pt
    /// of ink on screen, instead of shrinking a 20 pt symbol into a 20 pt box.
    static let size = NSSize(width: 22, height: 22)

    /// `symbolName == nil` means the monochrome Wijeti mark (minimal or no active wallpaper).
    static func image(symbolName: String?, artwork: NSImage? = nil) -> NSImage {
        if let artwork, artwork.size.width > 0, artwork.size.height > 0 {
            return artworkImage(artwork)
        }
        guard let symbolName else { return mark(template: true) }
        let image = NSImage(size: size)
        image.lockFocus()
        draw(symbol: symbolName)
        image.unlockFocus()
        image.isTemplate = true
        return image
    }

    /// A square crop of the cover, rounded and outlined so it reads on a light menu bar.
    private static func artworkImage(_ artwork: NSImage) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = NSRect(x: 1, y: 1, width: 20, height: 20)
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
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
            xRadius: 4.5,
            yRadius: 4.5
        )
        NSColor.labelColor.withAlphaComponent(0.5).setStroke()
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
        let rect = NSRect(x: 2.5, y: 2.5, width: 17, height: 17)
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        path.lineWidth = 2
        path.stroke()
        path.move(to: NSPoint(x: 7, y: 13.5))
        path.line(to: NSPoint(x: 17, y: 13.5))
        path.move(to: NSPoint(x: 7, y: 8.5))
        path.line(to: NSPoint(x: 17, y: 8.5))
        path.stroke()
        image.unlockFocus()
        image.isTemplate = template
        return image
    }

    private static func draw(symbol name: String) {
        let configuration = NSImage.SymbolConfiguration(pointSize: 22, weight: .bold)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return }
        symbol.draw(
            in: NSRect(x: 0, y: 0, width: 22, height: 22),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
    }
}
