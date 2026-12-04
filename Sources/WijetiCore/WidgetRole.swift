import Foundation

/// What a widget is *for*, independent of how it is drawn.
///
/// The desktop can otherwise show the same thing twice — a Depth Clock scene next to a clock
/// widget, or the frosted Music Dock next to a Now Playing card — because ids and renderers do
/// not know they are the same surface. A role is that knowledge.
public enum WidgetRole: String, CaseIterable, Codable, Sendable {
    /// The clock band inside an active Depth scene.
    case depthClock
    /// A media card. At most one may be visible; the frosted Music Dock wins.
    case nowPlaying
    case calendar
    case weather
    /// A system readout (battery, disk, crypto, progress…).
    case system
    /// The one-time "Hi, …" example widget.
    case onboarding
    case other
}

/// Maps shipped preset ids, native kinds and manifest ids to a role.
///
/// A manifest may also declare `role` explicitly; `Preset` carries that optional value, and this
/// resolver is the fallback for widgets that were installed before roles existed.
public enum WidgetRoleResolver {
    /// Shipped presets, keyed by their folder/file name.
    public static let presetRoles: [String: WidgetRole] = [
        "DigitalClock": .depthClock,
        "DigitalClock.widget": .depthClock,
        "NowPlaying": .nowPlaying,
        "NowPlaying.widget": .nowPlaying,
        "Calendar": .calendar,
        "Calendar.widget": .calendar,
        "LiquidGlassCalendar": .calendar,
        "LiquidGlassCalendar.widget": .calendar,
        "WeatherNow": .weather,
        "WeatherNow.widget": .weather,
        "GettingStarted": .onboarding,
        "GettingStarted.jsx": .onboarding,
        "GPULoad": .system,
        "GPULoad.widget": .system,
        "NetworkSpeed": .system,
        "NetworkSpeed.widget": .system,
    ]

    public static func role(for kind: NativeWidgetKind) -> WidgetRole {
        switch kind {
        case .digitalClock: return .depthClock
        case .nowPlaying: return .nowPlaying
        case .calendar: return .calendar
        case .weather: return .weather
        case .battery, .diskLoad, .dayProgress, .lyrics, .crypto, .quote, .magic8Ball,
             .systemTelemetry, .gpu, .networkSpeed:
            return .system
        // A desktop flip clock and a photo frame are not the Depth Clock: nothing owns them, so
        // several may sit side by side without the role policy fighting them.
        case .flipClock, .photo:
            return .other
        }
    }

    /// The role for a server-reported widget: explicit manifest id first, then its file name,
    /// then the native renderer, then `.other`.
    public static func role(widgetID: String, filePath: String? = nil) -> WidgetRole {
        for candidate in [widgetID, filePath].compactMap({ $0 }) {
            let name = (candidate as NSString).lastPathComponent
            let stem = name.split(separator: ".").first.map(String.init) ?? name
            if let exact = presetRoles[candidate] ?? presetRoles[name] ?? presetRoles[stem] {
                return exact
            }
        }
        // KatiKati's bundled boxes are system readouts (todo, progress, storage, capture,
        // keep-awake). They have no native renderer here, so name the role by family.
        for candidate in [widgetID, filePath].compactMap({ $0 }) {
            if (candidate as NSString).lastPathComponent.hasPrefix("KatiKati") {
                return .system
            }
        }
        if let kind = NativeWidgetRouting.kind(for: widgetID, filePath: filePath) {
            return role(for: kind)
        }
        return .other
    }
}
