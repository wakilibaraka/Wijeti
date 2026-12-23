import Foundation

public typealias WidgetCardStyle = LockScreenCardStyle

public struct WidgetVisualStyle: Codable, Equatable, Sendable {
    public var accentHex: String?
    public var font: String?
    public var opacity: Double?
    public var surface: WidgetCardStyle?
    /// Glass treatment for a frosted surface (specular rim, thinner tint). Decoded with a
    /// default so every instance written before the flag existed still loads.
    public var glass: Bool?

    public init() {}
}

public struct WidgetInstance: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var kind: NativeWidgetKind
    public var sourceWidgetID: String
    public var style: WidgetVisualStyle? = nil
    public var isFloatingAboveWindows: Bool? = nil
    public var isHidden: Bool? = nil
    public var use24Hour: Bool? = nil
    public var city: String? = nil
    public var photoSource: String? = nil
    public var refreshInterval: Double? = nil
    /// Rows shown on a System Telemetry card. `nil` means every row this Mac can fill.
    public var telemetryRows: [TelemetryRow]? = nil
    /// Opt-in critical alert, in minutes. `nil` is off (the default).
    public var criticalAlertMinutes: Double? = nil

    public init(kind: NativeWidgetKind, sourceWidgetID: String) {
        id = "native:" + sourceWidgetID
        self.kind = kind
        self.sourceWidgetID = sourceWidgetID
    }

    public func duplicate() -> Self {
        var copy = self
        copy.id = "native:" + UUID().uuidString
        copy.isHidden = nil
        return copy
    }
}
