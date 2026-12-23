import Foundation

/// How the menu-bar status item presents itself.
///
/// `adaptive` is the default: it chooses the most useful content for the current state. The
/// other modes pin one kind of content. They only change what the *item* shows: the popover and
/// the right-click menu are identical in every mode.
public enum MenuBarDisplayMode: String, CaseIterable, Identifiable, Sendable {
    /// Chooses music, a guard reason, weather, the phase, or the mark, in that order.
    case adaptive
    /// Phase symbol plus a coloured status dot.
    case phasePulse
    /// Phase symbol plus the current temperature.
    case weatherGlance
    /// Equaliser glyph or album artwork plus the current track title while audio plays.
    case nowPlaying
    /// The monochrome Wijeti mark, nothing else.
    case minimal

    public var id: String { rawValue }

    /// Short English label for the model and for accessibility fallbacks.
    public var title: String {
        switch self {
        case .adaptive: return "Adaptive"
        case .phasePulse: return "Phase"
        case .weatherGlance: return "Weather"
        case .nowPlaying: return "Music"
        case .minimal: return "Minimal"
        }
    }

    /// True when the item may show album artwork.
    public var canShowArtwork: Bool {
        self == .adaptive || self == .nowPlaying
    }
}

/// Which temperature unit the menu bar's weather glance uses.
public enum MenuBarTemperatureUnit: String, CaseIterable, Identifiable, Sendable {
    case matchWidgets
    case celsius
    case fahrenheit

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .matchWidgets: return "Match widgets"
        case .celsius: return "Celsius"
        case .fahrenheit: return "Fahrenheit"
        }
    }

    /// Resolves the menu-bar setting against the weather widgets' own unit.
    public func usesFahrenheit(widgetValue: Bool) -> Bool {
        switch self {
        case .matchWidgets: return widgetValue
        case .celsius: return false
        case .fahrenheit: return true
        }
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
    /// Shows the current track's cover in the status item when the mode supports it. On by default.
    public var showsArtwork: Bool
    /// The unit for the menu bar's temperature. Follows the widgets by default.
    public var temperatureUnit: MenuBarTemperatureUnit

    public static let modeKey = "com.wijeti.menuBar.displayMode"
    public static let interactiveKey = "com.wijeti.menuBar.interactiveWidgets"
    public static let calmKey = "com.wijeti.menuBar.calmDesktop"
    public static let activeSceneKey = "com.wijeti.menuBar.activeScenePresetID"
    public static let showsArtworkKey = "com.wijeti.menuBar.showsArtwork"
    public static let temperatureUnitKey = "com.wijeti.menuBar.temperatureUnit"
    public static let defaultScenePresetID = "fuji-919"

    public init(
        mode: MenuBarDisplayMode = .adaptive,
        calmDesktop: Bool = false,
        activeScenePresetID: String = MenuBarPreferences.defaultScenePresetID,
        interactiveWidgets: Bool = false,
        showsArtwork: Bool = true,
        temperatureUnit: MenuBarTemperatureUnit = .matchWidgets
    ) {
        self.mode = mode
        self.calmDesktop = calmDesktop
        self.activeScenePresetID = activeScenePresetID
        self.interactiveWidgets = interactiveWidgets
        self.showsArtwork = showsArtwork
        self.temperatureUnit = temperatureUnit
    }

    public static func load(defaults: UserDefaults = AppDefaults.current) -> MenuBarPreferences {
        MenuBarPreferences(
            mode: defaults.string(forKey: modeKey)
                .flatMap(MenuBarDisplayMode.init(rawValue:)) ?? .adaptive,
            // `object(forKey:)` so an unset key is "off", not "whatever bool() defaults to".
            calmDesktop: defaults.object(forKey: calmKey) as? Bool ?? false,
            activeScenePresetID: defaults.string(forKey: activeSceneKey)
                .flatMap { $0.isEmpty ? nil : $0 } ?? defaultScenePresetID,
            interactiveWidgets: defaults.object(forKey: interactiveKey) as? Bool ?? false,
            showsArtwork: defaults.object(forKey: showsArtworkKey) as? Bool ?? true,
            temperatureUnit: defaults.string(forKey: temperatureUnitKey)
                .flatMap(MenuBarTemperatureUnit.init(rawValue:)) ?? .matchWidgets
        )
    }

    public func save(defaults: UserDefaults = AppDefaults.current) {
        defaults.set(mode.rawValue, forKey: Self.modeKey)
        defaults.set(calmDesktop, forKey: Self.calmKey)
        defaults.set(activeScenePresetID, forKey: Self.activeSceneKey)
        defaults.set(interactiveWidgets, forKey: Self.interactiveKey)
        defaults.set(showsArtwork, forKey: Self.showsArtworkKey)
        defaults.set(temperatureUnit.rawValue, forKey: Self.temperatureUnitKey)
    }

    /// Posted by any surface that changed these, so the status item can redraw without polling.
    public static let didChangeNotification = Notification.Name("com.wijeti.menuBarPreferencesDidChange")
}
