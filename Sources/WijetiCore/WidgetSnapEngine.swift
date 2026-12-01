import CoreGraphics
import Foundation

/// A line the editor draws while a drag or resize is snapped.
public struct SnapGuide: Equatable, Sendable {
    public enum Orientation: String, Sendable { case vertical, horizontal }

    public var orientation: Orientation
    /// x for a vertical guide, y for a horizontal one, in the canvas' top-left space.
    public var position: Double
    public var start: Double
    public var end: Double

    public init(orientation: Orientation, position: Double, start: Double, end: Double) {
        self.orientation = orientation
        self.position = position
        self.start = start
        self.end = end
    }
}

/// The snapped frame plus the guides that produced it.
public struct WidgetSnapResult: Equatable, Sendable {
    public var frame: CGRect
    public var guides: [SnapGuide]

    public init(frame: CGRect, guides: [SnapGuide] = []) {
        self.frame = frame
        self.guides = guides
    }
}

/// Pure geometry for the desktop editor: no AppKit, no screen objects, no globals.
///
/// Coordinates are display-local with a top-left origin, matching `NativeWidgetPlacement`
/// and the editor overlay. The work area passed in already excludes the menu bar and Dock.
public struct WidgetSnapEngine: Sendable {
    public var threshold: Double
    public var margins: [Double]
    /// `nil` disables grid snapping. Holding Option in the editor turns an 8 pt grid on.
    public var gridSize: Double?
    public var snapsToCenter: Bool
    public var snapsToSiblings: Bool

    public init(
        threshold: Double = 8,
        margins: [Double] = [16, 24],
        gridSize: Double? = nil,
        snapsToCenter: Bool = true,
        snapsToSiblings: Bool = true
    ) {
        self.threshold = threshold
        self.margins = margins
        self.gridSize = gridSize
        self.snapsToCenter = snapsToCenter
        self.snapsToSiblings = snapsToSiblings
    }

    /// Snaps a moving frame inside `bounds`, optionally aligning with sibling frames.
    public func snap(_ frame: CGRect, in bounds: CGRect,
                     siblings: [CGRect] = []) -> WidgetSnapResult {
        var result = frame
        var guides: [SnapGuide] = []

        let xTargets = horizontalTargets(in: bounds, siblings: siblings)
        let yTargets = verticalTargets(in: bounds, siblings: siblings)

        if let match = bestMatch(for: [frame.minX, frame.midX, frame.maxX], targets: xTargets) {
            result.origin.x += match.delta
            guides.append(SnapGuide(
                orientation: .vertical,
                position: match.position,
                start: min(bounds.minY, frame.minY),
                end: max(bounds.maxY, frame.maxY)
            ))
        } else if let grid = gridSize, grid > 0 {
            result.origin.x = (result.origin.x / grid).rounded() * grid
        }

        if let match = bestMatch(for: [frame.minY, frame.midY, frame.maxY], targets: yTargets) {
            result.origin.y += match.delta
            guides.append(SnapGuide(
                orientation: .horizontal,
                position: match.position,
                start: min(bounds.minX, frame.minX),
                end: max(bounds.maxX, frame.maxX)
            ))
        } else if let grid = gridSize, grid > 0 {
            result.origin.y = (result.origin.y / grid).rounded() * grid
        }

        // Snapping must never push a card out of reach; clamping wins over a guide.
        let clampedX = min(max(result.minX, bounds.minX), bounds.maxX - result.width)
        let clampedY = min(max(result.minY, bounds.minY), bounds.maxY - result.height)
        if clampedX != result.minX { result.origin.x = clampedX }
        if clampedY != result.minY { result.origin.y = clampedY }
        return WidgetSnapResult(frame: result, guides: guides)
    }

    /// Keeps a resized frame at least `minimum` in both directions and inside `bounds`.
    public func clampResize(_ frame: CGRect, in bounds: CGRect,
                            minimum: CGSize = WidgetGeometry.minimumSize) -> CGRect {
        var result = frame.standardized
        result.size.width = min(max(result.width, minimum.width), bounds.width)
        result.size.height = min(max(result.height, minimum.height), bounds.height)
        let x = min(max(result.minX, bounds.minX), bounds.maxX - result.width)
        let y = min(max(result.minY, bounds.minY), bounds.maxY - result.height)
        return CGRect(x: x, y: y, width: result.width, height: result.height)
    }

    private struct Target {
        var position: Double
        var isSibling: Bool
    }

    private struct Match {
        var delta: Double
        var position: Double
    }

    private func horizontalTargets(in bounds: CGRect, siblings: [CGRect]) -> [Target] {
        var targets: [Target] = [
            Target(position: bounds.minX, isSibling: false),
            Target(position: bounds.maxX, isSibling: false),
        ]
        for margin in margins {
            targets.append(Target(position: bounds.minX + margin, isSibling: false))
            targets.append(Target(position: bounds.maxX - margin, isSibling: false))
        }
        if snapsToCenter {
            targets.append(Target(position: bounds.midX, isSibling: false))
        }
        if snapsToSiblings {
            for sibling in siblings {
                targets.append(Target(position: sibling.minX, isSibling: true))
                targets.append(Target(position: sibling.midX, isSibling: true))
                targets.append(Target(position: sibling.maxX, isSibling: true))
            }
        }
        return targets
    }

    private func verticalTargets(in bounds: CGRect, siblings: [CGRect]) -> [Target] {
        var targets: [Target] = [
            Target(position: bounds.minY, isSibling: false),
            Target(position: bounds.maxY, isSibling: false),
        ]
        for margin in margins {
            targets.append(Target(position: bounds.minY + margin, isSibling: false))
            targets.append(Target(position: bounds.maxY - margin, isSibling: false))
        }
        if snapsToCenter {
            targets.append(Target(position: bounds.midY, isSibling: false))
        }
        if snapsToSiblings {
            for sibling in siblings {
                targets.append(Target(position: sibling.minY, isSibling: true))
                targets.append(Target(position: sibling.midY, isSibling: true))
                targets.append(Target(position: sibling.maxY, isSibling: true))
            }
        }
        return targets
    }

    /// The smallest movement within the threshold wins. Screen targets beat sibling targets on
    /// an exact tie, so a card on the screen edge keeps that edge instead of jumping to a
    /// neighbour that happens to line up there.
    private func bestMatch(for edges: [Double], targets: [Target]) -> Match? {
        var best: (delta: Double, target: Target)?
        for edge in edges {
            for target in targets {
                let delta = target.position - edge
                guard abs(delta) <= threshold else { continue }
                if let current = best {
                    if abs(delta) < abs(current.delta) - 0.0001 {
                        best = (delta, target)
                    } else if abs(abs(delta) - abs(current.delta)) <= 0.0001,
                              current.target.isSibling, !target.isSibling {
                        best = (delta, target)
                    }
                } else {
                    best = (delta, target)
                }
            }
        }
        guard let best else { return nil }
        return Match(delta: best.delta, position: best.target.position)
    }
}
