import CoreGraphics
import Foundation

/// One widget the solver may place.
public struct LayoutCandidate: Equatable, Sendable {
    public var id: String
    public var size: CGSize
    /// Where the widget would like to be, in the same top-left canvas coordinates as `size`.
    /// `nil` means "let the solver choose a rail".
    public var preferred: CGRect?
    public var role: WidgetRole
    /// A locked widget is clamped but never moved or resized by the solver.
    public var isLocked: Bool

    public init(
        id: String,
        size: CGSize,
        preferred: CGRect? = nil,
        role: WidgetRole = .other,
        isLocked: Bool = false
    ) {
        self.id = id
        self.size = size
        self.preferred = preferred
        self.role = role
        self.isLocked = isLocked
    }
}

public struct LayoutSolution: Equatable, Sendable {
    public var frames: [String: CGRect]
    /// Widgets no slot could hold. They are still returned clamped; the count is the warning.
    public var unresolved: [String]

    public init(frames: [String: CGRect] = [:], unresolved: [String] = []) {
        self.frames = frames
        self.unresolved = unresolved
    }
}

/// Places widgets inside a safe area without overlaps.
///
/// Deterministic by construction: candidates are processed in id order and each tries its
/// preferred frame first, then the nearest free slot on the Left or Right rail. Card sizes are
/// preserved (only shrunk when a card is larger than the whole area), so a crowded desktop
/// produces an `unresolved` list rather than silently scaling everything down.
public enum WidgetLayoutSolver {
    /// Minimum space between two cards.
    public static let gutter: CGFloat = 16
    /// Slot search step. Matches the editor's grid.
    public static let grid: CGFloat = 16

    private enum Rail {
        case left
        case right
    }

    public static func solve(
        candidates: [LayoutCandidate],
        in area: CGRect,
        avoiding zones: [CGRect] = []
    ) -> LayoutSolution {
        guard area.width > 0, area.height > 0 else {
            return LayoutSolution(frames: [:], unresolved: candidates.map(\.id))
        }

        var frames: [String: CGRect] = [:]
        var accepted: [CGRect] = []
        var unresolved: [String] = []

        func fits(_ rect: CGRect) -> Bool {
            guard rect.minX >= area.minX - 0.5,
                  rect.minY >= area.minY - 0.5,
                  rect.maxX <= area.maxX + 0.5,
                  rect.maxY <= area.maxY + 0.5
            else { return false }
            guard !zones.contains(where: { $0.intersects(rect) }) else { return false }
            return !accepted.contains {
                // Expanding one card by the full gutter guarantees the 16 pt gap between the
                // pair, not 8 pt from each half.
                $0.insetBy(dx: -gutter, dy: -gutter).intersects(rect)
            }
        }

        func accept(_ rect: CGRect, id: String) {
            frames[id] = rect
            accepted.append(rect)
        }

        // Locked cards claim their frames first: a movable card must never take the spot a
        // locked one is pinned to, whichever id sorts first.
        let ordered = candidates.sorted { lhs, rhs in
            if lhs.isLocked != rhs.isLocked { return lhs.isLocked }
            return lhs.id < rhs.id
        }

        for candidate in ordered {
            let width = min(candidate.size.width, area.width)
            let height = min(candidate.size.height, area.height)
            let size = CGSize(width: width, height: height)

            let preferred = candidate.preferred.map {
                DesktopSafeArea.clamp(
                    CGRect(origin: $0.origin, size: size),
                    to: area
                )
            }

            if candidate.isLocked, let preferred {
                accept(preferred, id: candidate.id)
                continue
            }

            if let preferred, fits(preferred) {
                accept(preferred, id: candidate.id)
                continue
            }

            let rails: [Rail]
            if let preferred, preferred.midX >= area.midX {
                rails = [.right, .left]
            } else {
                rails = [.left, .right]
            }

            var placed = false
            // Stay on the card's own rail and take the slot nearest its preferred position
            // first. Scanning from the top of the rail made a card that only needed a 16 pt
            // nudge jump to the far edge of the display.
            let targetY = preferred?.minY ?? area.minY
            for rail in rails {
                let x = rail == .left ? area.minX : area.maxX - size.width
                var starts: [CGFloat] = []
                var y = area.minY
                while y + size.height <= area.maxY + 0.5 {
                    starts.append(snapped(y, origin: area.minY))
                    y += grid
                }
                starts.sort { lhs, rhs in
                    let leftDistance = abs(lhs - targetY)
                    let rightDistance = abs(rhs - targetY)
                    return leftDistance == rightDistance ? lhs < rhs : leftDistance < rightDistance
                }
                for start in starts {
                    let rect = CGRect(
                        // Rails sit exactly on the safe area's edges. Snapping this x pushed a
                        // right-rail card past maxX, so every right slot failed and the card
                        // fell through to the left rail.
                        x: x,
                        y: start,
                        width: size.width,
                        height: size.height
                    )
                    if fits(rect) {
                        accept(rect, id: candidate.id)
                        placed = true
                        break
                    }
                }
                if placed { break }
            }

            if !placed {
                let fallback = preferred ?? DesktopSafeArea.clamp(
                    CGRect(x: area.minX, y: area.minY, width: size.width, height: size.height),
                    to: area
                )
                accept(fallback, id: candidate.id)
                unresolved.append(candidate.id)
            }
        }

        return LayoutSolution(frames: frames, unresolved: unresolved.sorted())
    }

    /// Moves one unlocked widget out of `zones` using the same rail solver as auto-arrange.
    /// Used before pushing stored geometry into a web/JSX widget whose saved frame overlaps a
    /// KatiKati folder box or a depth zone. Locked widgets keep their user-pinned frame.
    public static func resolvePreferred(
        id: String = "widget",
        proposed: CGRect,
        in area: CGRect,
        avoiding zones: [CGRect] = [],
        isLocked: Bool = false
    ) -> CGRect {
        let clamped = DesktopSafeArea.clamp(proposed, to: area)
        guard !isLocked,
              area.width > 0, area.height > 0,
              zones.contains(where: { $0.intersects(clamped) }) else { return clamped }
        let solution = solve(
            candidates: [LayoutCandidate(id: id, size: proposed.size, preferred: proposed, isLocked: false)],
            in: area,
            avoiding: zones
        )
        return solution.frames[id] ?? clamped
    }

    /// Rounds a coordinate to the grid relative to the area's own origin, so a display whose
    /// safe area starts at 20 pt still lands on whole grid steps.
    private static func snapped(_ value: CGFloat, origin: CGFloat) -> CGFloat {
        origin + ((value - origin) / grid).rounded() * grid
    }
}
