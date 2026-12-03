import CoreGraphics

/// Where the desktop warning sits.
///
/// The toast is about the Dock, so it must not look like part of it. It clears whichever is
/// higher — the work area the app draws in, or the dock band KatiKati published — and then keeps
/// a visible gap on top of that, so the copy never sits flush against the dock's edge.
public enum WarningToastPlacement {
    /// Clearance kept between the toast and whatever is below it.
    public static let gap: CGFloat = 22

    /// Clearance kept between the top-center pill and the menu bar / notch.
    public static let topGap: CGFloat = 12

    /// The top-center pill's bottom-left corner, in Cocoa screen points.
    ///
    /// `visibleFrame.maxY` is already below the menu bar and the notch, so 12 pt under it is
    /// clear on every display shape. The pill never approaches the Dock.
    public static func topOrigin(
        toastSize: CGSize,
        visibleFrame: CGRect,
        gap: CGFloat = WarningToastPlacement.topGap
    ) -> CGPoint {
        let x = visibleFrame.midX - toastSize.width / 2
        let y = visibleFrame.maxY - toastSize.height - gap
        return CGPoint(x: x, y: max(y, visibleFrame.minY + 4))
    }

    /// The toast's bottom-left corner, in Cocoa screen points.
    ///
    /// `dockTop` is the upper edge of a visible dock band (Cocoa, bottom-left origin). A dock that
    /// hides itself reserves nothing, so callers pass `nil` for it and only the work area counts.
    public static func origin(
        toastSize: CGSize,
        screen: CGRect,
        visibleFrame: CGRect,
        dockTop: CGFloat? = nil,
        gap: CGFloat = WarningToastPlacement.gap
    ) -> CGPoint {
        let floor = max(visibleFrame.minY, dockTop.map { min($0, visibleFrame.maxY) } ?? visibleFrame.minY)
        let x = visibleFrame.midX - toastSize.width / 2
        let lowest = floor + gap
        // A short display must still show the whole toast: give up the gap, not the toast.
        let highest = max(visibleFrame.maxY - toastSize.height - gap, visibleFrame.minY + 4)
        return CGPoint(x: x, y: min(lowest, max(highest, visibleFrame.minY + 4)))
    }
}
