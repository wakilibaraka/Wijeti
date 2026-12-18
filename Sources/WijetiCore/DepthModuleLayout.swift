import CoreGraphics
import Foundation

/// One independently placed desktop scene module. The id is stable so its frame can live in
/// `widget-layout.json` beside every other widget.
public enum DepthModuleKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case clock, date, weather, battery, calendar, music

    public var id: String { moduleID }
    public var moduleID: String { "depth.\(rawValue)" }
    public var title: String {
        switch self {
        case .clock: return "Clock"
        case .date: return "Date"
        case .weather: return "Weather"
        case .battery: return "Battery"
        case .calendar: return "Calendar"
        case .music: return "Music"
        }
    }

    public static func kind(forModuleID id: String) -> DepthModuleKind? {
        allCases.first { $0.moduleID == id }
    }
}

/// Which scene modules are on. Stored with the Depth wallpaper settings; position, size and lock
/// state live in the shared widget layout store under each module's stable id.
public struct DepthModuleSwitches: Codable, Equatable, Sendable {
    public var clock: Bool
    public var date: Bool
    public var weather: Bool
    public var battery: Bool
    public var calendar: Bool
    public var music: Bool

    public init(
        clock: Bool = true,
        date: Bool = true,
        weather: Bool = true,
        battery: Bool = true,
        calendar: Bool = true,
        music: Bool = false
    ) {
        self.clock = clock
        self.date = date
        self.weather = weather
        self.battery = battery
        self.calendar = calendar
        self.music = music
    }

    public subscript(kind: DepthModuleKind) -> Bool {
        get {
            switch kind {
            case .clock: return clock
            case .date: return date
            case .weather: return weather
            case .battery: return battery
            case .calendar: return calendar
            case .music: return music
            }
        }
        set {
            switch kind {
            case .clock: clock = newValue
            case .date: date = newValue
            case .weather: weather = newValue
            case .battery: battery = newValue
            case .calendar: calendar = newValue
            case .music: music = newValue
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case clock, date, weather, battery, calendar, music
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clock = try c.decodeIfPresent(Bool.self, forKey: .clock) ?? true
        date = try c.decodeIfPresent(Bool.self, forKey: .date) ?? true
        weather = try c.decodeIfPresent(Bool.self, forKey: .weather) ?? true
        battery = try c.decodeIfPresent(Bool.self, forKey: .battery) ?? true
        calendar = try c.decodeIfPresent(Bool.self, forKey: .calendar) ?? true
        music = try c.decodeIfPresent(Bool.self, forKey: .music) ?? false
    }
}

/// Pure layout for the six scene modules. The clock frame is the single source of truth shared
/// by the wallpaper surface, the companion overlay, the editor and the studio preview.
public enum DepthModuleLayout {
    public static let gutter: Double = 16
    public static let margin: Double = 20

    public static func size(for kind: DepthModuleKind) -> CGSize {
        switch kind {
        case .clock: return CGSize(width: 760, height: 340)
        case .date: return CGSize(width: 72, height: 26)
        case .weather: return CGSize(width: 72, height: 26)
        case .battery: return CGSize(width: 140, height: 42)
        case .calendar: return CGSize(width: 168, height: 166)
        case .music: return CGSize(width: 440, height: 118)
        }
    }

    /// Smallest readable size per scene module. Scene modules are smaller than ordinary desktop
    /// cards, so the generic 120×70 card minimum must not grow Date, Weather or Battery on drag.
    public static func minimumSize(for kind: DepthModuleKind) -> CGSize {
        switch kind {
        case .clock: return CGSize(width: 240, height: 120)
        case .date: return CGSize(width: 48, height: 20)
        case .weather: return CGSize(width: 48, height: 20)
        case .battery: return CGSize(width: 96, height: 30)
        case .calendar: return CGSize(width: 120, height: 120)
        case .music: return CGSize(width: 320, height: 112)
        }
    }

    /// The default clock box. This is the painted band, not the full canvas the surface draws
    /// on: the digits are centred in it and the foreground cutout still sits above them.
    public static func clockFrame(canvas: NativeWidgetSize, style: DepthClockStyle) -> CGRect {
        let width = max(1, canvas.width)
        let height = max(1, canvas.height)
        let font = width * style.clampedFontSizeVw / 100
        let top = max(24, height * 0.14 + height * style.clampedOffsetYPercent / 100)
        let boxWidth = min(width * 0.86, font * 2.7)
        let boxHeight = min(height - top, font * 1.05)
        return CGRect(
            x: (width - boxWidth) / 2,
            y: min(max(0, top), max(0, height - boxHeight)),
            width: boxWidth,
            height: max(1, boxHeight)
        )
    }

    /// Default frames for every module on a canvas with a top-left origin. The clock is fixed
    /// for this pass; every other module is solved around it so the calendar never lands on the
    /// clock. Music is off by default but still gets a bottom-centre frame when enabled.
    public static func defaultFrames(
        canvas: NativeWidgetSize,
        clockStyle: DepthClockStyle,
        clockFrame fixedClock: CGRect? = nil
    ) -> [DepthModuleKind: CGRect] {
        let area = CGRect(origin: .zero, size: CGSize(width: canvas.width, height: canvas.height))
        let clock = fixedClock ?? clockFrame(canvas: canvas, style: clockStyle)
        var result: [DepthModuleKind: CGRect] = [.clock: clock]
        guard area.width > 1, area.height > 1 else { return result }

        let batterySize = size(for: .battery)
        let calendarSize = size(for: .calendar)
        let dateSize = size(for: .date)
        let weatherSize = size(for: .weather)
        let musicSize = size(for: .music)

        let batteryPreferred = clamp(
            CGRect(x: area.minX + 28, y: area.minY + 20, width: batterySize.width, height: batterySize.height),
            to: area
        )
        let calendarPreferred = clamp(
            CGRect(x: area.minX + 28, y: batteryPreferred.maxY + gutter,
                   width: calendarSize.width, height: calendarSize.height),
            to: area
        )
        let pairWidth = dateSize.width + gutter + weatherSize.width
        let pairX = area.midX - pairWidth / 2
        let datePreferred = clamp(
            CGRect(x: pairX, y: area.minY + 4, width: dateSize.width, height: dateSize.height),
            to: area
        )
        let weatherPreferred = clamp(
            CGRect(x: datePreferred.maxX + gutter, y: area.minY + 4,
                   width: weatherSize.width, height: weatherSize.height),
            to: area
        )
        let musicPreferred = clamp(
            CGRect(x: area.midX - musicSize.width / 2,
                   y: area.maxY - musicSize.height - 24,
                   width: musicSize.width, height: musicSize.height),
            to: area
        )

        let candidates: [LayoutCandidate] = [
            LayoutCandidate(id: DepthModuleKind.date.moduleID, size: dateSize, preferred: datePreferred),
            LayoutCandidate(id: DepthModuleKind.weather.moduleID, size: weatherSize, preferred: weatherPreferred),
            LayoutCandidate(id: DepthModuleKind.battery.moduleID, size: batterySize, preferred: batteryPreferred),
            LayoutCandidate(id: DepthModuleKind.calendar.moduleID, size: calendarSize, preferred: calendarPreferred),
            LayoutCandidate(id: DepthModuleKind.music.moduleID, size: musicSize, preferred: musicPreferred),
        ]
        let solution = WidgetLayoutSolver.solve(candidates: candidates, in: area, avoiding: [clock])
        for kind in DepthModuleKind.allCases where kind != .clock {
            result[kind] = solution.frames[kind.moduleID]
                ?? clamp(CGRect(origin: .zero, size: size(for: kind)), to: area)
        }
        return result
    }

    /// Resolves saved frames over defaults. A stored frame is a deliberate user placement and is
    /// kept even if it overlaps something; missing modules are solved around it.
    public static func resolve(
        canvas: NativeWidgetSize,
        clockStyle: DepthClockStyle,
        stored: [DepthModuleKind: WidgetGeometry]
    ) -> [DepthModuleKind: CGRect] {
        let area = CGRect(origin: .zero, size: CGSize(width: canvas.width, height: canvas.height))
        // Solve defaults around the clock frame the user will actually see, after clamping.
        let storedClock = stored[.clock]?.clamped(to: area, minimumSize: minimumSize(for: .clock)).frame
        var result = defaultFrames(canvas: canvas, clockStyle: clockStyle, clockFrame: storedClock)
        for (kind, geometry) in stored {
            result[kind] = geometry.clamped(
                to: area,
                minimumSize: minimumSize(for: kind)
            ).frame
        }
        return result
    }

    private static func clamp(_ rect: CGRect, to area: CGRect) -> CGRect {
        DesktopSafeArea.clamp(rect, to: area)
    }
}
