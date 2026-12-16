import CoreGraphics
import Foundation

/// The part of a display widgets may use.
///
/// The system already removes the menu bar, the notch and the native Dock from
/// `NSScreen.visibleFrame`. On top of that this subtracts the dock band KatiKati publishes over
/// the bridge (so Wijeti's cards never sit behind Dock II) and then a breathing margin.
///
/// The result is a **placement** rectangle, not a scale factor: cards keep their own size and are
/// packed into it. The old dock-clearance experiment trimmed the work area and then uniformly
/// scaled the whole layout, which moved cards out of sight; nothing here scales anything.
public enum DesktopSafeArea {
    /// Breathing room kept between a widget and the safe area's edge.
    public static let margin: CGFloat = 20

    /// A published band may be wrong (a stale file, a dock mid-animation). Cap what it can take
    /// so one bad value cannot shrink the usable desktop to nothing.
    public static let maximumDockInset: CGFloat = 160

    /// Builds the safe area for one display.
    ///
    /// - Parameters:
    ///   - visible: `NSScreen.visibleFrame`, in Cocoa screen points.
    ///   - dockBands: the bands KatiKati published for this or any display; ones that do not
    ///     intersect `visible` are ignored.
    public static func area(visible: CGRect, dockBands: [DockBand],
                            clearanceBands: [ClearanceBand] = []) -> CGRect {
        var minX = visible.minX
        var minY = visible.minY
        var maxX = visible.maxX
        var maxY = visible.maxY

        func trim(_ bridgeRect: BridgeRect, autoHide: Bool) {
            guard !autoHide else { return }
            let rect = CGRect(bridgeRect)
            let overlap = rect.intersection(visible)
            guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { return }
            switch WidgetPlacementRules.edge(for: bridgeRect, on: BridgeRect(visible)) {
            case "bottom":
                minY += min(overlap.height, maximumDockInset)
            case "top":
                maxY -= min(overlap.height, maximumDockInset)
            case "left":
                minX += min(overlap.width, maximumDockInset)
            case "right":
                maxX -= min(overlap.width, maximumDockInset)
            default:
                break
            }
        }

        for band in dockBands { trim(band.rect, autoHide: band.autoHide) }
        // SideDeck and edge bars hug a screen edge; desktop boxes are free-floating obstacles
        // returned by `desktopBoxObstacles` instead of trimming an edge.
        for band in clearanceBands where band.surface != .desktopBox {
            trim(band.rect, autoHide: band.autoHide)
        }

        minX += margin
        minY += margin
        maxX -= margin
        maxY -= margin

        return CGRect(
            x: minX,
            y: minY,
            width: max(0, maxX - minX),
            height: max(0, maxY - minY)
        )
    }

    /// Active KatiKati desktop folder boxes that intersect `area`, ready for `WidgetLayoutSolver.avoiding`.
    public static func desktopBoxObstacles(_ bands: [ClearanceBand], in area: CGRect) -> [CGRect] {
        bands.compactMap { band in
            guard band.surface == .desktopBox, !band.autoHide else { return nil }
            let rect = CGRect(band.rect)
            return rect.intersects(area) ? rect : nil
        }
    }


    /// Converts KatiKati desktop folder box bands into the local top-left canvas coordinates of
    /// `area` (a Cocoa screen-space safe area). Every Wijeti placement surface uses this one
    /// conversion, so a folder box can never overlap a native widget, a web widget or a manual
    /// layout target differently.
    public static func desktopBoxObstaclesLocal(
        _ bands: [ClearanceBand],
        screenFrame: CGRect,
        safeArea: CGRect
    ) -> [CGRect] {
        let local = CGRect(origin: .zero, size: safeArea.size)
        return bands.compactMap { band in
            guard band.surface == .desktopBox, !band.autoHide else { return nil }
            let global = CGRect(band.rect)
            guard global.intersects(screenFrame) else { return nil }
            let localRect = CGRect(x: global.minX - safeArea.minX,
                                   y: safeArea.maxY - global.maxY,
                                   width: global.width, height: global.height)
            return localRect.intersects(local) ? localRect : nil
        }
    }

    /// All auto-placement obstacles for one display, in the same local top-left coordinates as
    /// the widget canvas: active folder boxes plus the depth clock/music zones when a scene owns
    /// the desktop.
    public static func clearanceObstacles(
        safeArea: CGRect,
        screenFrame: CGRect,
        clearanceBands: [ClearanceBand],
        depthActive: Bool
    ) -> [CGRect] {
        let local = CGRect(origin: .zero, size: safeArea.size)
        return protectedZones(in: local, depthActive: depthActive)
            + desktopBoxObstaclesLocal(clearanceBands, screenFrame: screenFrame, safeArea: safeArea)
    }

    /// The upper-center band the Depth Clock owns while a scene is active, in a canvas with a
    /// top-left origin.
    public static func depthClockZone(in area: CGRect) -> CGRect {
        let width = min(area.width * 0.5, 620)
        let height = min(area.height * 0.34, 240)
        return CGRect(x: area.midX - width / 2, y: area.minY, width: width, height: height)
    }

    /// The bottom-center band the frosted Music Dock owns while a scene is active.
    public static func musicDockZone(in area: CGRect) -> CGRect {
        let width = min(area.width * 0.45, 560)
        let height = min(area.height * 0.22, 150)
        return CGRect(
            x: area.midX - width / 2,
            y: area.maxY - height,
            width: width,
            height: height
        )
    }

    /// Zones no regular widget may auto-place into. Empty when nothing protects the area.
    public static func protectedZones(in area: CGRect, depthActive: Bool,
                                      clearanceBands: [ClearanceBand] = []) -> [CGRect] {
        var zones = desktopBoxObstacles(clearanceBands, in: area)
        if depthActive {
            zones.append(depthClockZone(in: area))
            zones.append(musicDockZone(in: area))
        }
        return zones
    }

    /// Clamps a rectangle inside `area`, preserving its size unless it is larger than the area.
    public static func clamp(_ rect: CGRect, to area: CGRect) -> CGRect {
        var result = rect
        result.size.width = min(result.width, area.width)
        result.size.height = min(result.height, area.height)
        result.origin.x = min(max(result.minX, area.minX), area.maxX - result.width)
        result.origin.y = min(max(result.minY, area.minY), area.maxY - result.height)
        return result
    }
}
