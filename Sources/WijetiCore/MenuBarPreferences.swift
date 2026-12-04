import Foundation

/// How the menu-bar status item presents itself.
///
/// Four modes, cycled from the popover footer. They only change what the *item* shows: the
/// popover and the right-click menu are identical in every mode.
public enum MenuBarDisplayMode: String, CaseIterable, Identifiable, Sendable {
    /// Phase symbol plus a coloured status dot. The default.
    case phasePulse
    /// Phase symbol plus the current temperature.
    case weatherGlance
    /// Equaliser glyph plus the current track title while audio plays.
    case nowPlaying
    /// The monochrome Wijeti mark, nothing else.
    case minimal

    public var id: String { rawValue }

    /// Short label for the footer cycler and the menu.
    public var title: String {
        switch self {
        case .phasePulse: return "Phase"
        case .weatherGlance: return "Weather"
        case .nowPlaying: return "Music"
        case .minimal: return "Minimal"
        }
    }

    /// The next mode in the footer cycler, wrapping at the end.
    public var next: MenuBarDisplayMode {
        let all = Self.allCases
        let index = all.firstIndex(of: self) ?? 0
        return all[(index + 1) % all.count]
    }
}

/// Menu-bar chrome preferences.
///
/// Deliberately `UserDefaults` rather than one of the JSON files: this is window/surface state,
/// it has no server-side writer, and it must survive independently of the widget directory.
/// Follows `WidgetPlacementPreferences`: unknown or missing values fall back to the defaults, and
/// an unset boolean means "on" rather than "off".
public struct MenuBarPreferences: Equatable, Sendable {
    public var mode: MenuBarDisplayMode
    /// Dims desktop widgets so the scene reads while you work. Off by default.
    public var calmDesktop: Bool
    /// The Whole-Mac Scene Preset last applied from either the popover or the Studio, so the two
    /// surfaces agree on which tile wears the active ring.
    public var activeScenePresetID: String
    /// Lets widget pages receive clicks so a widget's own buttons work. Off by default: while it
    /// is on, the desktop underneath a widget layer cannot be clicked either.
    public var interactiveWidgets: Bool

    public static let modeKey = "com.wijeti.menuBar.displayMode"
    public static let interactiveKey = "com.wijeti.menuBar.interactiveWidgets"
    public static let calmKey = "com.wijeti.menuBar.calmDesktop"
    public static let activeSceneKey = "com.wijeti.menuBar.activeScenePresetID"
    public static let defaultScenePresetID = "fuji-919"

    public init(
        mode: MenuBarDisplayMode = .phasePulse,
        calmDesktop: Bool = false,
        activeScenePresetID: String = MenuBarPreferences.defaultScenePresetID,
        interactiveWidgets: Bool = false
    ) {
        self.mode = mode
        self.calmDesktop = calmDesktop
        self.activeScenePresetID = activeScenePresetID
        self.interactiveWidgets = interactiveWidgets
    }

    public static func load(defaults: UserDefaults = .standard) -> MenuBarPreferences {
        MenuBarPreferences(
            mode: defaults.string(forKey: modeKey)
                .flatMap(MenuBarDisplayMode.init(rawValue:)) ?? .phasePulse,
            // `object(forKey:)` so an unset key is "off", not "whatever bool() defaults to".
            calmDesktop: defaults.object(forKey: calmKey) as? Bool ?? false,
            activeScenePresetID: defaults.string(forKey: activeSceneKey)
                .flatMap { $0.isEmpty ? nil : $0 } ?? defaultScenePresetID,
            interactiveWidgets: defaults.object(forKey: interactiveKey) as? Bool ?? false
        )
    }

    public func save(defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: Self.modeKey)
        defaults.set(calmDesktop, forKey: Self.calmKey)
        defaults.set(activeScenePresetID, forKey: Self.activeSceneKey)
        defaults.set(interactiveWidgets, forKey: Self.interactiveKey)
    }

    /// Posted by any surface that changed these, so the status item can redraw without polling.
    public static let didChangeNotification = Notification.Name("com.wijeti.menuBarPreferencesDidChange")
}
