import CoreGraphics
import Foundation

/// Where a widget is pinned when its display changes shape.
///
/// The anchor is what makes a 4K-to-built-in-display move keep a widget in the corner the
/// user chose instead of leaving it off-screen: the edge distances are preserved, not the
/// absolute origin.
public enum WidgetAnchor: String, CaseIterable, Codable, Sendable {
    case topLeft, topCenter, topRight
    case centerLeft, center, centerRight
    case bottomLeft, bottomCenter, bottomRight

    public var isLeft: Bool { self == .topLeft || self == .centerLeft || self == .bottomLeft }
    public var isRight: Bool { self == .topRight || self == .centerRight || self == .bottomRight }
    public var isTop: Bool { self == .topLeft || self == .topCenter || self == .topRight }
    public var isBottom: Bool { self == .bottomLeft || self == .bottomCenter || self == .bottomRight }

    public var displayName: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topCenter: return "Top Center"
        case .topRight: return "Top Right"
        case .centerLeft: return "Center Left"
        case .center: return "Center"
        case .centerRight: return "Center Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomCenter: return "Bottom Center"
        case .bottomRight: return "Bottom Right"
        }
    }
}

/// Wijeti draws every widget on one shared canvas per display and layer (one SwiftUI canvas for native
/// widgets, one WKWebView for imported widgets). An OS window level applies to a whole window, so a
/// per-widget "window level" can only be approximated as draw order within that canvas. Separate
/// per-level OS windows were considered and rejected: they would split the shared surface, break
/// hit-testing and the layout editor, and add a window host per card for no user-visible benefit.
/// Draw order is therefore expressed only through `WidgetGeometry.zIndex`; there is no stored
/// per-widget window level.
///
/// One widget's geometry on one display, in display-local points with a top-left origin.
public struct WidgetGeometry: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var anchor: WidgetAnchor
    public var contentScale: Double
    public var isLocked: Bool
    public var zIndex: Int

    public static let minimumSize = CGSize(width: 120, height: 70)
    public static let scaleRange = 0.5...2.5

    public init(
        frame: CGRect,
        anchor: WidgetAnchor = .topLeft,
        contentScale: Double = 1,
        isLocked: Bool = false,
        zIndex: Int = 0
    ) {
        x = frame.minX
        y = frame.minY
        width = frame.width
        height = frame.height
        self.anchor = anchor
        self.contentScale = contentScale
        self.isLocked = isLocked
        self.zIndex = zIndex
    }

    public var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    /// Never smaller than a readable card, never scaled outside the documented range.
    public func normalized(minimumSize: CGSize = WidgetGeometry.minimumSize) -> WidgetGeometry {
        var copy = self
        copy.width = max(minimumSize.width, width)
        copy.height = max(minimumSize.height, height)
        copy.contentScale = min(max(contentScale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
        return copy
    }

    /// Keeps the frame inside the work area. A card larger than the screen is shrunk first,
    /// then placed at the nearest edge, so it is always reachable by the editor.
    public func clamped(to bounds: CGRect,
                        minimumSize: CGSize = WidgetGeometry.minimumSize) -> WidgetGeometry {
        var copy = normalized(minimumSize: minimumSize)
        copy.width = min(copy.width, bounds.width)
        copy.height = min(copy.height, bounds.height)
        copy.x = min(max(copy.x, bounds.minX), bounds.maxX - copy.width)
        copy.y = min(max(copy.y, bounds.minY), bounds.maxY - copy.height)
        return copy
    }

    /// Rebuilds the origin from the anchor's edge distances after a display change.
    ///
    /// Example: a bottom-right card 40 pt from the right edge and 60 pt from the bottom stays
    /// 40/60 from those edges on the new display, even when it is half the resolution.
    public func reanchored(from oldBounds: CGRect, to newBounds: CGRect,
                           minimumSize: CGSize = WidgetGeometry.minimumSize) -> WidgetGeometry {
        var copy = self
        copy.width = min(width, newBounds.width)
        copy.height = min(height, newBounds.height)

        let leftDistance = x - oldBounds.minX
        let rightDistance = oldBounds.maxX - (x + width)
        let topDistance = y - oldBounds.minY
        let bottomDistance = oldBounds.maxY - (y + height)
        let centerXDistance = (x + width / 2) - oldBounds.midX
        let centerYDistance = (y + height / 2) - oldBounds.midY

        if anchor.isLeft {
            copy.x = newBounds.minX + leftDistance
        } else if anchor.isRight {
            copy.x = newBounds.maxX - rightDistance - copy.width
        } else {
            copy.x = newBounds.midX + centerXDistance - copy.width / 2
        }

        if anchor.isTop {
            copy.y = newBounds.minY + topDistance
        } else if anchor.isBottom {
            copy.y = newBounds.maxY - bottomDistance - copy.height
        } else {
            copy.y = newBounds.midY + centerYDistance - copy.height / 2
        }
        return copy.clamped(to: newBounds, minimumSize: minimumSize)
    }

    private enum CodingKeys: String, CodingKey {
        case x, y, width, height, anchor, contentScale, isLocked, zIndex
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 320
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 180
        anchor = try c.decodeIfPresent(WidgetAnchor.self, forKey: .anchor) ?? .topLeft
        contentScale = try c.decodeIfPresent(Double.self, forKey: .contentScale) ?? 1
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        zIndex = try c.decodeIfPresent(Int.self, forKey: .zIndex) ?? 0
    }
}

/// A display's widget geometries, plus the display frame they were authored against, so a
/// resolution change can be detected and re-anchored without guessing.
public struct WidgetDisplayLayout: Codable, Equatable, Sendable {
    public var displayFrame: CGRect
    public var widgets: [String: WidgetGeometry]

    public init(displayFrame: CGRect = .zero, widgets: [String: WidgetGeometry] = [:]) {
        self.displayFrame = displayFrame
        self.widgets = widgets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        displayFrame = try c.decodeIfPresent(CGRect.self, forKey: .displayFrame) ?? .zero
        widgets = try c.decodeIfPresent([String: WidgetGeometry].self, forKey: .widgets) ?? [:]
    }
}

/// The on-disk layout document: per-display geometry keyed by a stable display UUID, with a
/// fallback profile for displays that have never been seen before.
public struct WidgetLayoutDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public var schemaVersion: Int
    public var displays: [String: WidgetDisplayLayout]
    public var fallback: WidgetDisplayLayout
    public var instances: [String: WidgetInstance] = [:]
    public var migratedNativeKinds: Set<NativeWidgetKind> = []

    public init(
        schemaVersion: Int = WidgetLayoutDocument.currentSchemaVersion,
        displays: [String: WidgetDisplayLayout] = [:],
        fallback: WidgetDisplayLayout = WidgetDisplayLayout()
    ) {
        self.schemaVersion = schemaVersion
        self.displays = displays
        self.fallback = fallback
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 0
        displays = try c.decodeIfPresent([String: WidgetDisplayLayout].self, forKey: .displays) ?? [:]
        fallback = try c.decodeIfPresent(WidgetDisplayLayout.self, forKey: .fallback) ?? WidgetDisplayLayout()
        instances = (try? c.decodeIfPresent([String: WidgetInstance].self, forKey: .instances)) ?? [:]
        migratedNativeKinds = (try? c.decodeIfPresent(Set<NativeWidgetKind>.self, forKey: .migratedNativeKinds)) ?? []
    }

    public func geometry(for widgetID: String, display: String) -> WidgetGeometry? {
        displays[display]?.widgets[widgetID] ?? fallback.widgets[widgetID]
    }

    public mutating func set(_ geometry: WidgetGeometry, for widgetID: String,
                             display: String, displayFrame: CGRect) {
        var layout = displays[display] ?? WidgetDisplayLayout(displayFrame: displayFrame)
        layout.displayFrame = displayFrame
        layout.widgets[widgetID] = geometry
        displays[display] = layout
    }

    public mutating func remove(_ widgetID: String, display: String) {
        displays[display]?.widgets.removeValue(forKey: widgetID)
        fallback.widgets.removeValue(forKey: widgetID)
    }

    /// Re-anchors every display that changed shape, once. The frame stored with each display
    /// is the one the geometry was authored on; after the update it is the new frame.
    public mutating func reanchor(to frames: [String: CGRect],
                                  minimumSizes: [String: CGSize] = [:]) {
        for (uuid, newFrame) in frames {
            guard var layout = displays[uuid], layout.displayFrame != .zero,
                  layout.displayFrame.size != newFrame.size else {
                displays[uuid]?.displayFrame = newFrame
                continue
            }
            let oldFrame = layout.displayFrame
            for (id, geometry) in layout.widgets {
                // Small scene modules keep their own readable minimum instead of growing to the
                // generic card size when a display changes resolution.
                layout.widgets[id] = geometry.reanchored(
                    from: oldFrame,
                    to: newFrame,
                    minimumSize: minimumSizes[id] ?? WidgetGeometry.minimumSize
                )
            }
            layout.displayFrame = newFrame
            displays[uuid] = layout
        }
    }
}

/// Reads and writes the layout document. The store is intentionally synchronous: the editor
/// saves on mouse-up and keyboard nudge, and a failed write must be visible in the log rather
/// than silently dropped by an async task.
public final class WidgetLayoutStore {
    public let url: URL
    public private(set) var document: WidgetLayoutDocument
    private let fileManager: FileManager

    public init(url: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let resolved = url ?? Self.defaultURL(fileManager: fileManager)
        self.url = resolved
        if let data = try? Data(contentsOf: resolved),
           let decoded = try? JSONDecoder().decode(WidgetLayoutDocument.self, from: data) {
            document = decoded
        } else {
            document = WidgetLayoutDocument()
        }
    }

    public static func defaultURL(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Wijeti", isDirectory: true)
            .appendingPathComponent("widget-layout.json")
    }

    public func register(_ instance: WidgetInstance) {
        guard document.instances[instance.id] == nil else { return }
        let previous = document
        document.instances[instance.id] = instance
        if document.migratedNativeKinds.insert(instance.kind).inserted {
            let legacyID = instance.kind.rawValue
            for key in Array(document.displays.keys) {
                if let geometry = document.displays[key]?.widgets.removeValue(forKey: legacyID) {
                    document.displays[key]?.widgets[instance.id] = geometry
                }
            }
            if let geometry = document.fallback.widgets.removeValue(forKey: legacyID) {
                document.fallback.widgets[instance.id] = geometry
            }
        }
        if !save() { document = previous }
    }

    @discardableResult
    public func saveInstance(_ instance: WidgetInstance) -> Bool {
        let previous = document
        document.instances[instance.id] = instance
        guard save() else {
            document = previous
            return false
        }
        return true
    }

    public func geometry(for widgetID: String, display: String) -> WidgetGeometry? {
        document.geometry(for: widgetID, display: display)
    }

    @discardableResult
    public func set(_ geometry: WidgetGeometry, for widgetID: String,
                    display: String, displayFrame: CGRect) -> Bool {
        document.set(geometry, for: widgetID, display: display, displayFrame: displayFrame)
        return save()
    }

    @discardableResult
    public func remove(_ widgetID: String, display: String) -> Bool {
        document.remove(widgetID, display: display)
        return save()
    }

    /// Restores only one display's entry, leaving the fallback profile untouched. Used by the
    /// Auto-Arrange undo so a widget that had no display geometry returns to its default.
    @discardableResult
    public func restore(
        _ geometry: WidgetGeometry?,
        for widgetID: String,
        display: String,
        displayFrame: CGRect
    ) -> Bool {
        let hasDisplayLayout = document.displays[display] != nil
        guard geometry != nil || hasDisplayLayout else { return true }
        var layout = document.displays[display] ?? WidgetDisplayLayout(displayFrame: displayFrame)
        layout.displayFrame = displayFrame
        if let geometry {
            layout.widgets[widgetID] = geometry
        } else {
            layout.widgets.removeValue(forKey: widgetID)
        }
        document.displays[display] = layout
        return save()
    }

    @discardableResult
    public func reanchor(to frames: [String: CGRect],
                         minimumSizes: [String: CGSize] = [:]) -> Bool {
        document.reanchor(to: frames, minimumSizes: minimumSizes)
        return save()
    }

    @discardableResult
    public func save() -> Bool {
        do {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(document).write(to: url, options: .atomic)
            return true
        } catch {
            NSLog("widget layout: save failed at %@: %@", url.path, error.localizedDescription)
            return false
        }
    }
}
