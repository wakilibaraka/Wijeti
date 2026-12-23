import CoreGraphics
import Foundation

/// The desktop-placement policies the user controls in Settings › Widgets.
///
/// These are app preferences, not per-widget settings: the widget server owns
/// `WidgetSettings.json`, and this is about how the desktop as a whole is laid out.
///
/// Widgets are placed inside `DesktopSafeArea`: the visible frame, every edge inset by a 20 pt
/// margin and by any dock band KatiKati publishes. Cards keep their size and are packed into
/// that rectangle — they are never uniformly scaled to fit it, which is what made the earlier
/// dock-clearance attempt move cards out of sight. `WidgetWorkArea` below stays as the untrimmed
/// query the coverage warning uses, so the warning and the placement measure different things.
public struct WidgetPlacementPreferences: Equatable, Sendable {
    public var overlap: WidgetOverlap
    /// Widgets are allowed to overlap; this only decides whether Wijeti says so. On by default —
    /// an overlap the user did not intend is usually a surprise, and the warning is ignorable.
    public var warnOnOverlap: Bool
    /// Whether a changed widget set is arranged without asking. Off by default: a launch must
    /// not move cards the user placed by hand. The toast's Auto-Arrange button still runs the
    /// solver while this is off, because that press is the request.
    public var autoArrange: Bool

    /// Retired: the dock is no longer reserved. Kept so a stale value in defaults can be cleared.
    public static let dockClearanceKey = "com.wijeti.widgets.dockClearance"
    public static let overlapKey = "com.wijeti.widgets.overlap"
    public static let warnOnOverlapKey = "com.wijeti.widgets.warnOnOverlap"
    public static let autoArrangeKey = "com.wijeti.widgets.autoArrange"

    public init(
        overlap: WidgetOverlap = .spread,
        warnOnOverlap: Bool = true,
        autoArrange: Bool = false
    ) {
        self.overlap = overlap
        self.warnOnOverlap = warnOnOverlap
        self.autoArrange = autoArrange
    }

    /// Unknown or missing values fall back to the safe pair, so a hand-edited defaults file can
    /// never leave widgets behind the dock.
    public static func load(defaults: UserDefaults = AppDefaults.current) -> WidgetPlacementPreferences {
        WidgetPlacementPreferences(
            overlap: defaults.string(forKey: overlapKey)
                .flatMap(WidgetOverlap.init(rawValue:)) ?? .spread,
            // `object(forKey:)` rather than `bool(forKey:)`: an unset key must mean "warn", not
            // "the user switched it off".
            warnOnOverlap: defaults.object(forKey: warnOnOverlapKey) as? Bool ?? true,
            // Same reason, opposite default: automatic arrangement is opt-in.
            autoArrange: defaults.bool(forKey: autoArrangeKey)
        )
    }

    public func save(defaults: UserDefaults = AppDefaults.current) {
        defaults.set(overlap.rawValue, forKey: Self.overlapKey)
        defaults.set(warnOnOverlap, forKey: Self.warnOnOverlapKey)
        defaults.set(autoArrange, forKey: Self.autoArrangeKey)
    }
}

// The contract keeps to plain numbers so it can be byte-identical in both apps; each app converts
// at its own boundary. These two initialisers are that boundary on the Wijeti side.
public extension BridgeRect {
    init(_ rect: CGRect) {
        self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }
}

public extension CGRect {
    init(_ rect: BridgeRect) {
        self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }
}

/// The untrimmed work area for one display: `NSScreen.visibleFrame`, whole.
///
/// This is kept for the coverage warning, which must measure what a card actually covers rather
/// than the rectangle placement used. Auto-layout goes through `DesktopSafeArea`, which does
/// subtract KatiKati's band — per edge and capped — and then packs fixed-size cards into the
/// result instead of scaling them.
public enum WidgetWorkArea {
    public static func area(screen: CGRect, visible: CGRect) -> CGRect {
        visible
    }

    /// How much of `frame` a visible dock band covers — the number the warning copy quotes.
    public static func coveredHeight(of frame: CGRect, bands: [DockBand], screen: CGRect) -> Double {
        guard WidgetPlacementRules.isCovered(BridgeRect(frame), by: bands, on: BridgeRect(screen)) else {
            return 0
        }
        return bands
            .filter { !$0.autoHide && $0.rect.intersects(BridgeRect(screen)) && $0.rect.intersects(BridgeRect(frame)) }
            .map { min(frame.maxY, $0.rect.maxY) - max(frame.minY, $0.rect.minY) }
            .max() ?? 0
    }
}

/// Whether a widget's frame may sit under a published dock band.
///
/// This is what the desktop warning is built on: the app never moves a widget for the dock, it
/// only says so. Frames are Cocoa coordinates (bottom-left origin), like the bands.
public enum WidgetPlacementWarning {
    /// The widgets a visible dock band covers, in the order they were given.
    public static func widgetsUnderDock(
        _ frames: [(id: String, rect: CGRect)],
        bands: [DockBand],
        screen: CGRect
    ) -> [String] {
        guard !bands.isEmpty else { return [] }
        return frames.compactMap { frame in
            WidgetWorkArea.coveredHeight(of: frame.rect, bands: bands, screen: screen) > 0
                ? frame.id : nil
        }
    }
}

