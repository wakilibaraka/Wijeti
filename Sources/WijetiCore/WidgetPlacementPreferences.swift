import CoreGraphics
import Foundation

/// The two desktop-placement policies the user controls in Settings › Widgets.
///
/// Both are app preferences, not per-widget settings: the widget server owns
/// `WidgetSettings.json`, and this is about how the desktop as a whole is laid out.
public struct WidgetPlacementPreferences: Equatable, Sendable {
    public var dockClearance: DockClearance
    public var overlap: WidgetOverlap
    /// Widgets are allowed to overlap; this only decides whether Wijeti says so. On by default —
    /// an overlap the user did not intend is usually a surprise, and the warning is ignorable.
    public var warnOnOverlap: Bool

    public static let dockClearanceKey = "com.wijeti.widgets.dockClearance"
    public static let overlapKey = "com.wijeti.widgets.overlap"
    public static let warnOnOverlapKey = "com.wijeti.widgets.warnOnOverlap"

    public init(dockClearance: DockClearance = .keepClear, overlap: WidgetOverlap = .spread,
                warnOnOverlap: Bool = true) {
        self.dockClearance = dockClearance
        self.overlap = overlap
        self.warnOnOverlap = warnOnOverlap
    }

    /// Unknown or missing values fall back to the safe pair, so a hand-edited defaults file can
    /// never leave widgets behind the dock.
    public static func load(defaults: UserDefaults = .standard) -> WidgetPlacementPreferences {
        WidgetPlacementPreferences(
            dockClearance: defaults.string(forKey: dockClearanceKey)
                .flatMap(DockClearance.init(rawValue:)) ?? .keepClear,
            overlap: defaults.string(forKey: overlapKey)
                .flatMap(WidgetOverlap.init(rawValue:)) ?? .spread,
            // `object(forKey:)` rather than `bool(forKey:)`: an unset key must mean "warn", not
            // "the user switched it off".
            warnOnOverlap: defaults.object(forKey: warnOnOverlapKey) as? Bool ?? true
        )
    }

    public func save(defaults: UserDefaults = .standard) {
        defaults.set(dockClearance.rawValue, forKey: Self.dockClearanceKey)
        defaults.set(overlap.rawValue, forKey: Self.overlapKey)
        defaults.set(warnOnOverlap, forKey: Self.warnOnOverlapKey)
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

/// The work area for one display: `NSScreen.visibleFrame` (the system Dock already removed) with
/// every dock band KatiKati publishes trimmed off by the shared rule.
public enum WidgetWorkArea {
    public static func area(
        screen: CGRect,
        visible: CGRect,
        bands: [DockBand],
        clearance: DockClearance,
        gap: Double = WidgetPlacementRules.defaultGap
    ) -> CGRect {
        CGRect(WidgetPlacementRules.clearingDock(
            BridgeRect(visible),
            screen: BridgeRect(screen),
            bands: bands,
            clearance: clearance,
            gap: gap
        ))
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
