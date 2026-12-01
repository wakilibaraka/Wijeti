import CoreGraphics

/// The geometry of the studio's lock-screen preview: a real-size lock screen scaled into whatever
/// space the canvas has, then multiplied by the user's zoom.
///
/// It lives in core so the proportions can be asserted without a window on screen: at every zoom
/// the card/screen ratio must stay the same, because zoom is a lens over a true-scale surface.
public struct LockScreenPreviewGeometry: Equatable, Sendable {
    /// The width a stacked lock card draws at, in display points, before layout scaling.
    public static let cardWidth: CGFloat = 280

    public let display: CGSize
    public let canvas: CGSize
    public let zoom: Double

    public init(display: CGSize, canvas: CGSize, zoom: Double) {
        self.display = display
        self.canvas = canvas
        self.zoom = zoom
    }

    /// Shrink the display to fit the canvas, keeping its aspect ratio.
    public var fit: CGFloat {
        guard display.width > 0, display.height > 0, canvas.width > 0, canvas.height > 0 else {
            return 0
        }
        return min(canvas.width / display.width, canvas.height / display.height)
    }

    /// What the display is drawn at: the fit factor times the zoom.
    public var scale: CGFloat { fit * CGFloat(zoom) }

    public var screenSize: CGSize {
        CGSize(width: display.width * scale, height: display.height * scale)
    }

    /// A card's width on screen, including the layout's own content scale.
    public func cardWidth(contentScale: Double) -> CGFloat {
        Self.cardWidth * CGFloat(contentScale) * scale
    }

    /// A card's width as a fraction of the drawn display. Independent of zoom and of canvas size,
    /// which is what makes the preview honest: only the reader's magnification changes.
    public func cardFraction(ofDisplay contentScale: Double) -> Double {
        guard display.width > 0 else { return 0 }
        return Double(Self.cardWidth * CGFloat(contentScale)) / Double(display.width)
    }
}
