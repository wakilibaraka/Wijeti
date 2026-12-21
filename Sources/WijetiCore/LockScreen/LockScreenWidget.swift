import Foundation

/// A card the lock surface can draw.
///
/// The kinds live in `WijetiCore` rather than the AppKit layer so presets, the settings file and
/// the studio can be described and tested without a screen.
public enum LockScreenWidget: String, Codable, CaseIterable, Identifiable, Sendable {
    case clock
    case calendar
    case weather
    case music
    case battery
    case nextEvent
    case glances

    public static let defaultCards: [Self] = allCases.filter { $0 != .clock }

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .clock: return "Clock"
        case .calendar: return "Calendar"
        case .weather: return "Weather"
        case .music: return "Now playing"
        case .battery: return "Battery"
        case .nextEvent: return "Next up"
        case .glances: return "Glances"
        }
    }

    public var detail: String {
        switch self {
        case .clock: return "Local time, updated every minute."
        case .calendar: return "The date plus the next events and holidays, up to three."
        case .weather: return "Temperature and place, as KatiKati reports them."
        case .music: return "Title and artist of what is playing."
        case .battery: return "Charge left, and whether the Mac is plugged in."
        case .nextEvent: return "A big countdown to the soonest thing on the calendar."
        case .glances: return "Small capsules for weather and the next event."
        }
    }

    /// SF Symbol the studio lists the card under.
    public var symbol: String {
        switch self {
        case .clock: return "clock"
        case .calendar: return "calendar"
        case .weather: return "cloud.sun.fill"
        case .music: return "music.note"
        case .battery: return "battery.75percent"
        case .nextEvent: return "hourglass"
        case .glances: return "circle.grid.2x2.fill"
        }
    }
}

/// How a card is drawn on the lock surface.
///
/// The surface composites over the real lock UI, so the style is a legibility decision as much as
/// a look: `.frosted` is the safe default over any picture, `.borderless` trusts the wallpaper to
/// carry the text (the rail in the Alpine reference), and `.obsidian` buys contrast where the
/// picture is bright. It lives in core so a scene preset can carry the choice to the studio, the
/// surface and the settings file without a screen being present.
public enum LockScreenCardStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case borderless
    case frosted
    case obsidian

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .borderless: return "Borderless"
        case .frosted: return "Frosted"
        case .obsidian: return "Obsidian"
        }
    }

    public var detail: String {
        switch self {
        case .borderless: return "Text straight on the picture, with a soft shadow for legibility."
        case .frosted: return "A translucent material card over the picture."
        case .obsidian: return "A dark, high-contrast card for busy or bright pictures."
        }
    }

    public var symbol: String {
        switch self {
        case .borderless: return "text.alignleft"
        case .frosted: return "rectangle.inset.filled"
        case .obsidian: return "rectangle.fill"
        }
    }
}
