import Foundation

/// The seven anchors the HUD can draw into. A nine-point grid's corners and edges, one per
/// zone, is what keeps an overlay readable over any scene without a free-form canvas.
public enum OverlayZone: String, Codable, CaseIterable, Sendable {
    case topLeft, topCenter, topRight
    case center
    case bottomLeft, bottomCenter, bottomRight

    public var title: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topCenter: return "Top Center"
        case .topRight: return "Top Right"
        case .center: return "Center"
        case .bottomLeft: return "Bottom Left"
        case .bottomCenter: return "Bottom Center"
        case .bottomRight: return "Bottom Right"
        }
    }

    /// Normalised anchor for a canvas, 0…1 from the top-left.
    public var anchor: (x: Double, y: Double) {
        switch self {
        case .topLeft: return (0, 0)
        case .topCenter: return (0.5, 0)
        case .topRight: return (1, 0)
        case .center: return (0.5, 0.5)
        case .bottomLeft: return (0, 1)
        case .bottomCenter: return (0.5, 1)
        case .bottomRight: return (1, 1)
        }
    }

    /// Row/column on the editor's 3×3 grid; the center row's left/right cells are unused.
    public var gridPosition: (row: Int, column: Int) {
        switch self {
        case .topLeft: return (0, 0)
        case .topCenter: return (0, 1)
        case .topRight: return (0, 2)
        case .center: return (1, 1)
        case .bottomLeft: return (2, 0)
        case .bottomCenter: return (2, 1)
        case .bottomRight: return (2, 2)
        }
    }

    public static func zone(row: Int, column: Int) -> OverlayZone? {
        allCases.first { $0.gridPosition.row == row && $0.gridPosition.column == column }
    }
}

public enum OverlayModuleKind: String, Codable, CaseIterable, Sendable {
    case clock, date, location, weather, nowPlaying, battery, customText
    /// GPU utilization, read only while this module is enabled.
    case gpu
    /// Live download/upload throughput.
    case network
    /// CPU utilization, from the same sampler as the desktop telemetry card.
    case cpu
    /// Memory in use, from the same sampler as the desktop telemetry card.
    case ram
    /// macOS thermal pressure.
    case thermal

    public var title: String {
        switch self {
        case .clock: return "Clock"
        case .date: return "Date"
        case .location: return "Location"
        case .weather: return "Weather"
        case .nowPlaying: return "Now Playing"
        case .battery: return "Battery"
        case .customText: return "Custom Text"
        case .gpu: return "GPU"
        case .network: return "Network"
        case .cpu: return "CPU"
        case .ram: return "RAM"
        case .thermal: return "Thermal"
        }
    }

    public var symbol: String {
        switch self {
        case .clock: return "clock"
        case .date: return "calendar"
        case .location: return "mappin.and.ellipse"
        case .weather: return "cloud.sun"
        case .nowPlaying: return "music.note"
        case .battery: return "battery.75"
        case .customText: return "textformat"
        case .gpu: return "speedometer"
        case .network: return "arrow.up.arrow.down"
        case .cpu: return "cpu"
        case .ram: return "memorychip"
        case .thermal: return "thermometer.medium"
        }
    }
}

public enum OverlayFontWeight: String, Codable, CaseIterable, Sendable {
    case light, regular, medium, semibold, bold

    public var title: String {
        switch self {
        case .light: return "Light"
        case .regular: return "Regular"
        case .medium: return "Medium"
        case .semibold: return "Semibold"
        case .bold: return "Bold"
        }
    }
}

/// One module's look. Stored per module so moving a module between zones keeps its styling.
public struct OverlayStyle: Codable, Equatable, Sendable {
    public var fontSize: Double
    public var weight: OverlayFontWeight
    /// `#RRGGBB`; the HUD validates it before drawing and falls back to white.
    public var colorHex: String
    public var shadowOpacity: Double
    /// Distance from the screen edge, in points.
    public var margin: Double

    public static let `default` = OverlayStyle(fontSize: 22, weight: .semibold,
                                               colorHex: "#FFFFFF", shadowOpacity: 0.55, margin: 36)

    public init(fontSize: Double, weight: OverlayFontWeight, colorHex: String,
                shadowOpacity: Double, margin: Double) {
        self.fontSize = fontSize
        self.weight = weight
        self.colorHex = colorHex
        self.shadowOpacity = shadowOpacity
        self.margin = margin
    }

    public var clampedFontSize: Double { min(max(fontSize, 9), 96) }
    public var clampedShadow: Double { min(max(shadowOpacity, 0), 1) }
    public var clampedMargin: Double { min(max(margin, 0), 240) }
}

public struct OverlayModule: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var kind: OverlayModuleKind
    public var zone: OverlayZone
    public var style: OverlayStyle
    /// Only used by `.customText`; other kinds ignore it.
    public var text: String
    public var isEnabled: Bool

    public init(id: String = UUID().uuidString, kind: OverlayModuleKind, zone: OverlayZone,
                style: OverlayStyle = .default, text: String = "Hello", isEnabled: Bool = true) {
        self.id = id
        self.kind = kind
        self.zone = zone
        self.style = style
        self.text = text
        self.isEnabled = isEnabled
    }
}

/// Everything the HUD draws, persisted as JSON next to the wallpaper settings.
public struct OverlayLayout: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var modules: [OverlayModule]

    public init(isEnabled: Bool = false, modules: [OverlayModule] = OverlayLayout.defaultModules) {
        self.isEnabled = isEnabled
        self.modules = modules
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        modules = try container.decodeIfPresent([OverlayModule].self, forKey: .modules) ?? []
    }

    /// A quiet first run: the time, bottom centre, and nothing else. A HUD that arrives with
    /// every module on covers the picture the user just chose.
    public static let defaultModules: [OverlayModule] = [
        OverlayModule(kind: .clock, zone: .bottomCenter, style: .default),
    ]

    /// Modules actually drawn: enabled, de-duplicated by zone (last wins), in zone order.
    public var activeModules: [OverlayModule] {
        var byZone: [OverlayZone: OverlayModule] = [:]
        for module in modules where module.isEnabled {
            byZone[module.zone] = module
        }
        return OverlayZone.allCases.compactMap { byZone[$0] }
    }

    public func modules(in zone: OverlayZone) -> [OverlayModule] {
        modules.filter { $0.zone == zone }
    }

    /// Moves a module to a zone, swapping with whatever already lives there.
    ///
    /// Two modules cannot share a zone: the HUD draws one per anchor, and leaving the old one in
    /// place made a move look like it had been ignored (the later module in the array won). A
    /// swap keeps every module visible and makes a drag between two occupied zones predictable.
    /// Returns the module that moved to the source zone, if any.
    @discardableResult
    public mutating func move(_ moduleID: String, to zone: OverlayZone) -> OverlayModule? {
        guard let index = modules.firstIndex(where: { $0.id == moduleID }) else { return nil }
        let source = modules[index].zone
        guard source != zone else { return nil }
        var displaced: OverlayModule?
        if let other = modules.firstIndex(where: { $0.id != moduleID && $0.zone == zone }) {
            displaced = modules[other]
            modules[other].zone = source
        }
        modules[index].zone = zone
        return displaced
    }
}

public final class OverlayLayoutStore {
    private let url: URL
    private let lock = NSRecursiveLock()

    public init(url: URL) { self.url = url }

    public func load() -> OverlayLayout {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url),
              let layout = try? JSONDecoder().decode(OverlayLayout.self, from: data)
        else { return OverlayLayout() }
        return layout
    }

    public func save(_ layout: OverlayLayout) throws {
        lock.lock(); defer { lock.unlock() }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(layout).write(to: url, options: .atomic)
    }
}
