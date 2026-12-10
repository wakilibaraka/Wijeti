import Foundation

/// Which engine is painting the desktop. Used for the popover's engine badge and for the one
/// honest "why is nothing moving" line a static scene deserves.
public enum MenuBarEngineKind: String, CaseIterable, Sendable {
    case depth
    case aerial
    case dynamic
    case vinyl
    case still
    case none

    public var title: String {
        switch self {
        case .depth: return "Depth"
        case .aerial: return "Aerial 4K"
        case .dynamic: return "Dynamic"
        case .vinyl: return "Vinyl"
        case .still: return "Still"
        case .none: return "Off"
        }
    }

    /// The noun the guard line uses, e.g. "Playing · Depth scene".
    public var sceneNoun: String {
        switch self {
        case .depth: return "Depth scene"
        case .aerial: return "Aerial video"
        case .dynamic: return "Dynamic scene"
        case .vinyl: return "Vinyl turntable"
        case .still: return "Still picture"
        case .none: return "No wallpaper"
        }
    }
}

/// The colour role of the 5 pt dot beside the phase symbol.
public enum MenuBarDotTone: String, Sendable {
    /// Live scene or video is actually playing.
    case playing
    /// Auto-paused by a guard: occlusion, battery, Low Power Mode, thermal pressure, camera.
    case guarded
    /// Calm Desktop is on, or the user paused by hand.
    case calm
}

/// Everything the status item and the popover's guard bar need, collected in one plain value so
/// the formatting rules stay testable without AppKit.
public struct MenuBarStatusInput: Equatable, Sendable {
    public var mode: MenuBarDisplayMode
    public var phase: DepthPhaseKind
    public var engine: MenuBarEngineKind
    /// True when the user paused by hand.
    public var isPaused: Bool
    /// The first guard that stopped playback, if any.
    public var pauseReason: PauseReason?
    /// Worst window coverage across displays, 0…1.
    public var coverage: Double
    /// The app covering the desktop, when the guard reason is `.hidden`.
    public var coveringApp: String?
    public var temperatureCelsius: Double?
    /// Readings follow the unit the weather widgets use.
    public var usesFahrenheit: Bool
    public var trackTitle: String?
    public var isTrackPlaying: Bool
    public var isCalm: Bool

    public init(
        mode: MenuBarDisplayMode = .adaptive,
        phase: DepthPhaseKind = .day,
        engine: MenuBarEngineKind = .none,
        isPaused: Bool = false,
        pauseReason: PauseReason? = nil,
        coverage: Double = 0,
        coveringApp: String? = nil,
        temperatureCelsius: Double? = nil,
        usesFahrenheit: Bool = false,
        trackTitle: String? = nil,
        isTrackPlaying: Bool = false,
        isCalm: Bool = false
    ) {
        self.mode = mode
        self.phase = phase
        self.engine = engine
        self.isPaused = isPaused
        self.pauseReason = pauseReason
        self.coverage = coverage
        self.coveringApp = coveringApp
        self.temperatureCelsius = temperatureCelsius
        self.usesFahrenheit = usesFahrenheit
        self.trackTitle = trackTitle
        self.isTrackPlaying = isTrackPlaying
        self.isCalm = isCalm
    }
}

/// The one thing an adaptive status item shows, chosen by priority.
public enum MenuBarAdaptiveContent: Equatable, Sendable {
    case music(title: String)
    case guarded(reason: String)
    case weather(temperature: String)
    case phase
    case mark

    /// Text beside the icon, or nil when the icon stands alone.
    public var title: String? {
        switch self {
        case .music(let title), .guarded(let title), .weather(let title): return title
        case .phase, .mark: return nil
        }
    }

    public var isMusic: Bool {
        if case .music = self { return true }
        return false
    }
}

/// Pure formatting for the menu-bar surfaces: no AppKit, no timers, no I/O.
public enum MenuBarStatusFormatter {
    /// Track titles are the one unbounded string a status item can show.
    public static let trackCharacterLimit = 18

    // MARK: Symbols

    public static func symbolName(for phase: DepthPhaseKind) -> String {
        switch phase {
        case .sunrise: return "sunrise.fill"
        case .day: return "sun.max.fill"
        case .sunset: return "sunset.fill"
        case .night: return "moon.fill"
        }
    }

    public static func symbolName(for input: MenuBarStatusInput) -> String? {
        switch input.mode {
        case .minimal:
            // The hand-drawn Wijeti mark, not an SF Symbol.
            return nil
        case .adaptive:
            switch adaptiveContent(for: input) {
            case .music: return "waveform"
            case .mark: return nil
            case .guarded: return "pause.circle.fill"
            case .weather, .phase: return symbolName(for: input.phase)
            }
        case .phasePulse where !input.isPaused && input.pauseReason != nil:
            return "pause.circle.fill"
        case .nowPlaying where input.isTrackPlaying:
            return "waveform"
        case .phasePulse, .weatherGlance, .nowPlaying:
            return symbolName(for: input.phase)
        }
    }

    // MARK: Adaptive content

    /// Chooses what the adaptive item shows, in priority order.
    ///
    /// 1. Music playing: the track title (and artwork, when the controller has it).
    /// 2. A guard paused playback: a short reason, so the amber dot has a cause beside it.
    /// 3. Weather available: the phase symbol and the temperature.
    /// 4. A wallpaper is active: the phase symbol.
    /// 5. Nothing is active: the Wijeti mark.
    public static func adaptiveContent(for input: MenuBarStatusInput) -> MenuBarAdaptiveContent {
        if input.isTrackPlaying,
           let title = input.trackTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            return .music(title: truncatedTrack(title))
        }
        if !input.isPaused, let reason = input.pauseReason {
            return .guarded(reason: adaptivePauseReason(reason, input: input))
        }
        if let temperature = temperatureText(
            celsius: input.temperatureCelsius,
            fahrenheit: input.usesFahrenheit
        ) {
            return .weather(temperature: temperature)
        }
        if input.engine != .none {
            return .phase
        }
        return .mark
    }

    /// A short reason for the adaptive item: "74% covered", not the popover's full sentence.
    public static func adaptivePauseReason(_ reason: PauseReason, input: MenuBarStatusInput) -> String {
        if reason == .hidden {
            return "\(coveragePercent(input.coverage))% covered"
        }
        return reason.title
    }

    // MARK: Dot

    public static func dotTone(_ input: MenuBarStatusInput) -> MenuBarDotTone {
        if input.isCalm || input.isPaused { return .calm }
        if input.pauseReason != nil { return .guarded }
        // Nothing is painting the desktop, so nothing is playing.
        if input.engine == .none { return .calm }
        return .playing
    }

    // MARK: Status text

    /// The text shown beside the icon, or nil for an icon-only item.
    public static func title(for input: MenuBarStatusInput) -> String? {
        switch input.mode {
        case .phasePulse, .minimal:
            return nil
        case .adaptive:
            return adaptiveContent(for: input).title
        case .weatherGlance:
            // Falls back to the phase-only item when no reading exists yet; the icon is already
            // the phase symbol, so an empty title is exactly `phasePulse`.
            return temperatureText(celsius: input.temperatureCelsius, fahrenheit: input.usesFahrenheit)
        case .nowPlaying:
            guard input.isTrackPlaying, let title = input.trackTitle, !title.isEmpty else { return nil }
            return truncatedTrack(title)
        }
    }

    /// `24°`, or `75°` in imperial, or nil when there is no reading.
    public static func temperatureText(celsius: Double?, fahrenheit: Bool) -> String? {
        guard let celsius, celsius.isFinite else { return nil }
        let value = fahrenheit ? celsius * 9 / 5 + 32 : celsius
        return "\(Int(value.rounded()))°"
    }

    /// Never breaks a word in the middle: cuts at the last space that still fits, else hard-cuts.
    public static func truncatedTrack(_ title: String, limit: Int = trackCharacterLimit) -> String {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > limit else { return text }
        let prefix = String(text.prefix(limit))
        if let lastSpace = prefix.lastIndex(of: " "), prefix.distance(from: prefix.startIndex, to: lastSpace) >= limit / 2 {
            return String(prefix[prefix.startIndex..<lastSpace])
        }
        return prefix
    }

    // MARK: Guard line

    /// One crisp line for the popover: what is happening and, when it is not playing, why.
    public static func guardLine(_ input: MenuBarStatusInput) -> String {
        if input.engine == .none && input.engine != .still {
            return "No live wallpaper"
        }
        if input.isPaused {
            return "Paused · you paused it"
        }
        if let reason = input.pauseReason {
            if reason == .hidden {
                let percent = coveragePercent(input.coverage)
                if let app = input.coveringApp, !app.isEmpty {
                    return "Paused · \(percent)% covered by \(app)"
                }
                return "Paused · \(percent)% covered by windows"
            }
            return "Paused · \(reason.title)"
        }
        if input.coverage >= 0.01 {
            return "Playing · \(coveragePercent(input.coverage))% covered"
        }
        return "Playing · \(input.engine.sceneNoun)"
    }

    /// The dot's accessible description, since colour alone is not a label.
    public static func toneDescription(_ tone: MenuBarDotTone) -> String {
        switch tone {
        case .playing: return "Playing"
        case .guarded: return "Paused by a guard"
        case .calm: return "Calm or manually paused"
        }
    }

    /// The status item's tooltip / accessibility label.
    public static func accessibilityLabel(_ input: MenuBarStatusInput) -> String {
        var parts = ["Wijeti", toneDescription(dotTone(input))]
        let line = guardLine(input)
        if !line.isEmpty { parts.append(line) }
        return parts.joined(separator: " — ")
    }

    static func coveragePercent(_ coverage: Double) -> Int {
        Int((min(max(coverage, 0), 1) * 100).rounded())
    }
}
