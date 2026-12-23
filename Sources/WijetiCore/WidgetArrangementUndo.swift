import CoreGraphics
import Foundation

/// The pre-arrange geometry for every widget a solve moved, kept for one undo step.
///
/// `geometry` is optional on purpose: a widget that had no display geometry before the solve
/// must return to its default placement, not to a copied fallback geometry.
public struct WidgetArrangementUndo: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var widgetID: String
        public var display: String
        public var displayFrame: CGRect
        public var geometry: WidgetGeometry?

        public init(widgetID: String, display: String, displayFrame: CGRect, geometry: WidgetGeometry?) {
            self.widgetID = widgetID
            self.display = display
            self.displayFrame = displayFrame
            self.geometry = geometry
        }
    }

    public var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    public var isEmpty: Bool { entries.isEmpty }
}

extension WidgetLayoutStore {
    /// Restores every widget captured before an Auto-Arrange pass.
    @discardableResult
    public func restore(_ undo: WidgetArrangementUndo) -> Bool {
        var success = true
        for entry in undo.entries {
            let restored = restore(
                entry.geometry,
                for: entry.widgetID,
                display: entry.display,
                displayFrame: entry.displayFrame
            )
            success = restored && success
        }
        return success
    }
}
