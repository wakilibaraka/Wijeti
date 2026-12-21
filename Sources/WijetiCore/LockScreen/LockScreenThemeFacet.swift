import Foundation

/// The three looks the reference screens describe, expressed on Wijeti's existing engines.
///
/// There is no separate lock renderer: an archetype is a named combination of a scene pack, a card
/// stack and a card style. That is deliberate — anything the lock screen can show, the desktop can
/// show the same way a second later, which is what makes the unlock seam invisible.
public enum LockSceneArchetype: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Alpine ridge, giant thin clock along the horizon, borderless rail of cards on the left.
    case alpineDepth = "alpine-depth"
    /// Airplane-window subject, minimal playback controls, moon and sunset clouds.
    case portalWindow = "portal-window"
    /// Centred album art with a checklist and a calendar on either side.
    case ambientAlbum = "ambient-album"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .alpineDepth: return "Alpine Depth"
        case .portalWindow: return "Portal Window"
        case .ambientAlbum: return "Ambient Album"
        }
    }

    public var detail: String {
        switch self {
        case .alpineDepth: return "The ridge carries a thin clock; cards sit quietly down the left."
        case .portalWindow: return "A framed sky with the subject in it, and playback only."
        case .ambientAlbum: return "Album art in the middle, the day's lists beside it."
        }
    }
}

/// Everything a scene preset says about the lock screen.
///
/// A scene used to stop at the desktop: pack, phase, clock, dock. The facet is the other half — the
/// same picture, the same clock, and the cards that will be waiting when the screen locks — so one
/// tap can theme the whole Mac. Decoding is tolerant in both directions: an older preset has no
/// facet, and a newer one may carry fields this build has never heard of.
public struct LockScreenThemeFacet: Codable, Equatable, Sendable {
    /// The cards to draw, in stack order.
    public var widgets: [LockScreenWidget]
    public var layout: LockScreenLayout
    /// The style every card uses unless it has its own.
    public var cardStyle: LockScreenCardStyle
    /// Per-card override, keyed by `LockScreenWidget.rawValue`.
    public var cardStyles: [String: LockScreenCardStyle]
    /// Write the scene's base frame to the macOS desktop picture, so the native lock screen and
    /// Wijeti's desktop surface show the same image.
    ///
    /// This facet is the **scene's intent**; `LockScreenSettings.matchesSystemWallpaper` is the
    /// **user's copy** and is what the scene sync actually reads. Both default to `false`: a preset
    /// or settings file that does not name the switch never swaps the desktop picture on its own.
    /// Applying a facet copies this value into the settings.
    public var matchesSystemWallpaper: Bool
    /// Which reference look this facet was built from, when it came from one.
    public var archetype: LockSceneArchetype?

    public init(
        widgets: [LockScreenWidget] = LockScreenWidget.defaultCards,
        layout: LockScreenLayout = LockScreenLayout(),
        cardStyle: LockScreenCardStyle = .frosted,
        cardStyles: [String: LockScreenCardStyle] = [:],
        matchesSystemWallpaper: Bool = false,
        archetype: LockSceneArchetype? = nil
    ) {
        self.widgets = widgets
        self.layout = layout.clamped()
        self.cardStyle = cardStyle
        self.cardStyles = cardStyles
        self.matchesSystemWallpaper = matchesSystemWallpaper
        self.archetype = archetype
    }

    public func shows(_ widget: LockScreenWidget) -> Bool { widgets.contains(widget) }

    /// The style this card is drawn with: its own override, else the stack's.
    public func style(for widget: LockScreenWidget) -> LockScreenCardStyle {
        cardStyles[widget.rawValue] ?? cardStyle
    }

    // MARK: - Decoding

    private enum CodingKeys: String, CodingKey {
        case widgets, layout, cardStyle, cardStyles, matchesSystemWallpaper, archetype
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // An empty list is a decision (every card off) and must not be replaced by the default.
        if let saved = try c.decodeIfPresent([String].self, forKey: .widgets) {
            var seen: Set<LockScreenWidget> = []
            widgets = saved
                .compactMap(LockScreenWidget.init(rawValue:))
                .filter { seen.insert($0).inserted }
        } else {
            widgets = LockScreenWidget.defaultCards
        }
        layout = (try c.decodeIfPresent(LockScreenLayout.self, forKey: .layout) ?? LockScreenLayout())
            .clamped()
        cardStyle = Self.style(from: try c.decodeIfPresent(String.self, forKey: .cardStyle))
            ?? .frosted
        var styles: [String: LockScreenCardStyle] = [:]
        if let raw = try c.decodeIfPresent([String: String].self, forKey: .cardStyles) {
            for (key, value) in raw {
                guard LockScreenWidget(rawValue: key) != nil, let style = Self.style(from: value) else {
                    continue
                }
                styles[key] = style
            }
        }
        cardStyles = styles
        matchesSystemWallpaper = try c.decodeIfPresent(Bool.self, forKey: .matchesSystemWallpaper) ?? false
        archetype = LockSceneArchetype(
            rawValue: (try c.decodeIfPresent(String.self, forKey: .archetype)) ?? ""
        )
    }

    /// Unknown styles are dropped rather than defaulted: a card that falls back to the stack's own
    /// style reads correctly, while one that silently became `.frosted` would look edited.
    private static func style(from raw: String?) -> LockScreenCardStyle? {
        guard let raw else { return nil }
        return LockScreenCardStyle(rawValue: raw)
    }
}
