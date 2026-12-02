import CoreGraphics
import Foundation

/// Proportional "contain" fitting geometry between a real display coordinate space
/// (for example `1440×900` or `1920×1080`) and any preview container size.
public struct ScreenPreviewGeometry: Equatable, Sendable {
    public let logicalSize: CGSize
    public let containerSize: CGSize

    public init(logicalSize: CGSize, containerSize: CGSize) {
        self.logicalSize = logicalSize
        self.containerSize = containerSize
    }

    public var aspectRatio: CGFloat {
        guard logicalSize.height > 0 else { return 16.0 / 10.0 }
        return logicalSize.width / logicalSize.height
    }

    /// Uniform scale factor `s = min(containerW / logicalW, containerH / logicalH)`.
    public var scale: CGFloat {
        guard logicalSize.width > 0, logicalSize.height > 0,
              containerSize.width > 0, containerSize.height > 0
        else { return 0 }
        return min(containerSize.width / logicalSize.width, containerSize.height / logicalSize.height)
    }

    public var fittedSize: CGSize {
        CGSize(width: logicalSize.width * scale, height: logicalSize.height * scale)
    }

    public func logicalToPreview(_ rect: CGRect) -> CGRect {
        let s = scale
        return CGRect(
            x: rect.origin.x * s,
            y: rect.origin.y * s,
            width: rect.size.width * s,
            height: rect.size.height * s
        )
    }

    public func previewToLogical(_ rect: CGRect) -> CGRect {
        let s = scale
        guard s > 0 else { return .zero }
        return CGRect(
            x: rect.origin.x / s,
            y: rect.origin.y / s,
            width: rect.size.width / s,
            height: rect.size.height / s
        )
    }

    public func clampLogicalRect(_ rect: CGRect, minSize: CGSize = CGSize(width: 120, height: 80)) -> CGRect {
        guard logicalSize.width > 0, logicalSize.height > 0 else { return .zero }
        let clampedW = min(max(rect.width, min(minSize.width, logicalSize.width)), logicalSize.width)
        let clampedH = min(max(rect.height, min(minSize.height, logicalSize.height)), logicalSize.height)
        let maxX = max(0, logicalSize.width - clampedW)
        let maxY = max(0, logicalSize.height - clampedH)
        return CGRect(
            x: min(max(rect.origin.x, 0), maxX),
            y: min(max(rect.origin.y, 0), maxY),
            width: clampedW,
            height: clampedH
        )
    }
}

/// Physical or simulated display input in AppKit desktop coordinates (`frame` bottom-left origin).
public struct DisplayFrameInput: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let frame: CGRect
    public let isPrimary: Bool

    public init(id: String, name: String, frame: CGRect, isPrimary: Bool) {
        self.id = id
        self.name = name
        self.frame = frame
        self.isPrimary = isPrimary
    }
}

/// Normalized multi-display rig layout preserving exact relative physical scale and aspect ratio
/// across connected screens inside any stage container, plus `Spanned` UV crop rects.
public struct DisplayTopologyLayout: Equatable, Sendable {
    public struct PositionedDisplay: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let isPrimary: Bool
        public let logicalSize: CGSize
        public let previewRect: CGRect
        public let spannedNormalizedCrop: CGRect
    }

    public let scale: CGFloat
    public let unionBounds: CGRect
    public let fittedUnionSize: CGSize
    public let items: [PositionedDisplay]

    public init(displays: [DisplayFrameInput], containerSize: CGSize, padding: CGFloat = 16) {
        let valid = displays.filter { $0.frame.width > 1 && $0.frame.height > 1 }
        guard !valid.isEmpty else {
            self.scale = 0
            self.unionBounds = .zero
            self.fittedUnionSize = .zero
            self.items = []
            return
        }

        // Convert AppKit bottom-left coordinates into top-left canvas coordinates by inverting Y
        // against the global maxY so monitor alignment matches macOS Displays arrangement.
        let globalMaxY = valid.map { $0.frame.maxY }.max() ?? 0
        let topLeftRects: [(DisplayFrameInput, CGRect)] = valid.map { d in
            let r = CGRect(
                x: d.frame.minX,
                y: globalMaxY - d.frame.maxY,
                width: d.frame.width,
                height: d.frame.height
            )
            return (d, r)
        }

        var union = topLeftRects[0].1
        for (_, r) in topLeftRects.dropFirst() {
            union = union.union(r)
        }
        self.unionBounds = union

        let availW = max(containerSize.width - padding * 2, 1)
        let availH = max(containerSize.height - padding * 2, 1)
        let s = (union.width > 0 && union.height > 0)
            ? min(availW / union.width, availH / union.height)
            : 0
        self.scale = s
        self.fittedUnionSize = CGSize(width: union.width * s, height: union.height * s)

        self.items = topLeftRects.map { (d, r) in
            let previewRect = CGRect(
                x: (r.minX - union.minX) * s,
                y: (r.minY - union.minY) * s,
                width: r.width * s,
                height: r.height * s
            )
            let crop = CGRect(
                x: (r.minX - union.minX) / max(union.width, 1),
                y: (r.minY - union.minY) / max(union.height, 1),
                width: r.width / max(union.width, 1),
                height: r.height / max(union.height, 1)
            )
            return PositionedDisplay(
                id: d.id,
                name: d.name,
                isPrimary: d.isPrimary,
                logicalSize: d.frame.size,
                previewRect: previewRect,
                spannedNormalizedCrop: crop
            )
        }
    }
}
