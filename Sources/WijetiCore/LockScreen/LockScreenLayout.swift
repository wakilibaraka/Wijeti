import Foundation

/// Where the lock card stack sits and how big it is.
///
/// Normalised so one layout works on every display: 0…1 across the screen, with the stack centred
/// on the anchor. Presets are one-tap starting points; dragging writes the anchor and leaves the
/// rest alone, which is why the numbers — not a preset name — are what gets saved.
public struct LockScreenLayout: Codable, Equatable, Sendable {
    /// Horizontal centre of the stack, 0 = left edge, 1 = right edge.
    public var anchorX: Double
    /// Vertical centre of the stack, 0 = top edge, 1 = bottom edge.
    public var anchorY: Double
    /// 0.75…1.5. The lock UI is fixed, so shrinking below 0.75 stops being readable.
    public var scale: Double
    /// Gap between cards, in points, before scaling.
    public var spacing: Double
    /// Cards down the screen instead of across it.
    public var stacksVertically: Bool

    public init(
        anchorX: Double = 0.5,
        anchorY: Double = 0.5,
        scale: Double = 1,
        spacing: Double = 12,
        stacksVertically: Bool = false
    ) {
        self.anchorX = anchorX
        self.anchorY = anchorY
        self.scale = scale
        self.spacing = spacing
        self.stacksVertically = stacksVertically
    }

    /// Limits applied to anything the user types or drags, so a stack can never be saved where the
    /// system clock (above) or the password field (below) makes it unreachable.
    public enum Limits {
        public static let anchorX = 0.10...0.90
        public static let anchorY = 0.16...0.78
        public static let scale = 0.75...1.50
        public static let spacing = 6.0...28.0
    }

    /// The same layout with every value inside its limits. Applied on load as well as on edit: a
    /// hand-edited settings file must not be able to park the cards off-screen.
    public func clamped() -> LockScreenLayout {
        var copy = self
        copy.anchorX = min(max(anchorX, Limits.anchorX.lowerBound), Limits.anchorX.upperBound)
        copy.anchorY = min(max(anchorY, Limits.anchorY.lowerBound), Limits.anchorY.upperBound)
        copy.scale = min(max(scale, Limits.scale.lowerBound), Limits.scale.upperBound)
        copy.spacing = min(max(spacing, Limits.spacing.lowerBound), Limits.spacing.upperBound)
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case anchorX, anchorY, scale, spacing, stacksVertically
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = LockScreenLayout()
        anchorX = try container.decodeIfPresent(Double.self, forKey: .anchorX) ?? fallback.anchorX
        anchorY = try container.decodeIfPresent(Double.self, forKey: .anchorY) ?? fallback.anchorY
        scale = try container.decodeIfPresent(Double.self, forKey: .scale) ?? fallback.scale
        spacing = try container.decodeIfPresent(Double.self, forKey: .spacing) ?? fallback.spacing
        stacksVertically = try container.decodeIfPresent(Bool.self, forKey: .stacksVertically)
            ?? fallback.stacksVertically
    }
}

/// One-tap starting points for where the stack goes.
public struct LockScreenLayoutPreset: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var detail: String
    public var layout: LockScreenLayout

    public init(id: String, title: String, detail: String, layout: LockScreenLayout) {
        self.id = id
        self.title = title
        self.detail = detail
        self.layout = layout
    }

    /// Five places a card stack reads well on macOS: the middle band, just under the clock, just
    /// above the password field (the two edges of the free area), the right of the field, and a
    /// vertical rail down the left.
    public static let all: [LockScreenLayoutPreset] = [
        .init(id: "middle", title: "Middle", detail: "Centred, clear of the clock and the field.",
              layout: LockScreenLayout(anchorX: 0.5, anchorY: 0.5)),
        .init(id: "below-clock", title: "Below the clock", detail: "Under the time, iOS-style.",
              layout: LockScreenLayout(anchorX: 0.5, anchorY: 0.34)),
        .init(id: "above-field", title: "Above the field", detail: "Just above your name.",
              layout: LockScreenLayout(anchorX: 0.5, anchorY: 0.64)),
        .init(id: "right", title: "Right side", detail: "Beside the password field.",
              layout: LockScreenLayout(anchorX: 0.76, anchorY: 0.66, scale: 0.9, stacksVertically: true)),
        .init(id: "rail", title: "Left rail", detail: "A column down the left edge.",
              layout: LockScreenLayout(anchorX: 0.2, anchorY: 0.5, scale: 0.9, stacksVertically: true)),
    ]
}

/// A named combination of cards and layout — "presets" in the studio's own sense: one click sets
/// both what is shown and where it sits.
public struct LockScreenPreset: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var detail: String
    public var widgets: [LockScreenWidget]
    public var layout: LockScreenLayout

    public init(id: String, title: String, detail: String,
                widgets: [LockScreenWidget], layout: LockScreenLayout) {
        self.id = id
        self.title = title
        self.detail = detail
        self.widgets = widgets
        self.layout = layout
    }

    /// The preset's cards in the order it lists them, duplicates dropped. The order is the stack
    /// order, so a preset can put the calendar above the weather and keep it that way.
    public var orderedWidgets: [LockScreenWidget] {
        var seen: Set<LockScreenWidget> = []
        return widgets.filter { seen.insert($0).inserted }
    }

    public static let all: [LockScreenPreset] = [
        .init(id: "essentials", title: "Essentials", detail: "Date, holidays, weather and the charge left.",
              widgets: [.calendar, .weather, .battery],
              layout: LockScreenLayout(anchorX: 0.5, anchorY: 0.5)),
        .init(id: "music", title: "Music first", detail: "The track, with the weather beside it.",
              widgets: [.music, .weather],
              layout: LockScreenLayout(anchorX: 0.5, anchorY: 0.36)),
        .init(id: "day", title: "Day ahead", detail: "Holidays, what is next, and a countdown.",
              widgets: [.calendar, .nextEvent, .weather],
              layout: LockScreenLayout(anchorX: 0.5, anchorY: 0.62)),
        .init(id: "minimal", title: "Minimal", detail: "Two capsules and the time left on the battery.",
              widgets: [.glances, .battery],
              layout: LockScreenLayout(anchorX: 0.5, anchorY: 0.68, scale: 0.9)),
        .init(id: "everything", title: "Everything", detail: "Every card, stacked down the left.",
              widgets: LockScreenWidget.allCases,
              layout: LockScreenLayout(anchorX: 0.22, anchorY: 0.5, scale: 0.85, spacing: 10,
                                       stacksVertically: true)),
    ]
}
