import Foundation

/// A card the lock surface can draw.
///
/// The kinds live in `WijetiCore` rather than the AppKit layer so presets, the settings file and
/// the studio can be described and tested without a screen.
public enum LockScreenWidget: String, Codable, CaseIterable, Identifiable, Sendable {
    case calendar
    case weather
    case music
    case battery
    case nextEvent
    case glances

    public var id: String { rawValue }

    public var title: String {
        switch self {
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
        case .calendar: return "calendar"
        case .weather: return "cloud.sun.fill"
        case .music: return "music.note"
        case .battery: return "battery.75percent"
        case .nextEvent: return "hourglass"
        case .glances: return "circle.grid.2x2.fill"
        }
    }
}
