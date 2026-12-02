import CoreGraphics
import Foundation

/// Pure geometry for moving a widget with a modifier-drag, outside Edit Desktop Layout.
///
/// Everything here is display-local: `WidgetGeometry` is top-left relative to the work area,
/// while AppKit and the shared bridge speak Cocoa (bottom-left, screen coordinates). The
/// conversions live here so the drag path and its tests agree on one definition.
public enum WidgetDrag {
    /// The on-screen rectangle for a stored geometry.
    public static func cocoaFrame(for geometry: WidgetGeometry, in area: CGRect) -> CGRect {
        CGRect(x: area.minX + geometry.x,
               y: area.maxY - geometry.y - geometry.height,
               width: geometry.width,
               height: geometry.height)
    }

    /// The stored geometry for an on-screen rectangle, keeping the scale, lock and order of
    /// `base` — only the frame is replaced.
    public static func geometry(for frame: CGRect, copying base: WidgetGeometry,
                                in area: CGRect) -> WidgetGeometry {
        WidgetGeometry(
            frame: CGRect(x: frame.minX - area.minX,
                          y: area.maxY - frame.maxY,
                          width: frame.width,
                          height: frame.height),
            anchor: base.anchor,
            contentScale: base.contentScale,
            isLocked: base.isLocked,
            zIndex: base.zIndex
        )
    }

    /// Where the card lands when the pointer travels from `origin` to `point`.
    ///
    /// Snapping and clamping come from `WidgetSnapEngine`, so a modifier-drag obeys exactly the
    /// same edges, margins, sibling alignment and grid as the editor.
    public static func moved(
        _ start: CGRect,
        from origin: CGPoint,
        to point: CGPoint,
        in bounds: CGRect,
        siblings: [CGRect] = [],
        snap: WidgetSnapEngine = WidgetSnapEngine()
    ) -> CGRect {
        let moved = start.offsetBy(dx: point.x - origin.x, dy: point.y - origin.y)
        return snap.snap(moved, in: bounds, siblings: siblings).frame
    }

/// The card under `point`, smallest first: a small card resting on a large one is what the
    /// pointer is aimed at.
    public static func hit(
        _ frames: [(id: String, rect: CGRect)],
        at point: CGPoint
    ) -> String? {
        frames
            .filter { $0.rect.contains(point) }
            .min { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }?
            .id
    }
}

/// Which modifier gesture starts a drag, and what each combination is allowed to do.
///
/// The editor and the desktop use the same vocabulary, so it lives in one place: `⌘` moves a
/// widget, `⌥` snaps it to the 8 pt grid, and `⌘⌥` also moves one that is locked — the deliberate
/// gesture that keeps a lock from turning into a wall you cannot move.
public enum WidgetDragPolicy {
    /// Only `⌘` starts a drag outside the editor; `⌥` alone keeps its editor meaning (grid).
    public static func starts(command: Bool) -> Bool { command }

    /// A locked widget does not move on a plain `⌘`-drag: the extra `⌥` is the "yes, really".
    public static func moves(locked: Bool, command: Bool, option: Bool) -> Bool {
        guard starts(command: command) else { return false }
        return !locked || option
    }

    /// `⌥` is the 8 pt grid, exactly as in Edit Desktop Layout.
    public static func usesGrid(option: Bool) -> Bool { option }
}
