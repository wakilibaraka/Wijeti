import Foundation

/// The widget kinds Wijeti ships as presets, rendered natively instead of through a web view.
///
/// Every case corresponds to a folder in `Resources/presets`. The mapping lives here (not in the
/// view layer) so a test can assert that every shipped preset has a native renderer and that an
/// unknown or user-imported widget falls back to the web path deliberately.
public enum NativeWidgetKind: String, CaseIterable, Codable, Sendable {
    case weather
    case nowPlaying
    case digitalClock
    case calendar
    case battery
    case diskLoad
    case dayProgress
    case lyrics
    case crypto
    case quote
    case magic8Ball
}

/// Which preset id renders natively.
public enum NativeWidgetRouting {
    /// Preset ids as shipped: `.widget` folders and loose `.jsx` files both resolve.
    public static let presetIDs: [String: NativeWidgetKind] = [
        "WeatherNow.widget": .weather,
        "NowPlaying.widget": .nowPlaying,
        "DigitalClock.widget": .digitalClock,
        "liquid-glass-calendar.widget": .calendar,
        "BatteryAndCpuRam.widget": .battery,
        "DiskLoad.widget": .diskLoad,
        "DayProgress.widget": .dayProgress,
        "SongLyrics.widget": .lyrics,
        "CryptoTicker.widget": .crypto,
        "QuoteOfTheDay.widget": .quote,
        "Magic8Ball.widget": .magic8Ball
    ]

    /// The kind for a preset id or an installed widget id, tolerating the suffixes and paths the
    /// server adds when it discovers widgets on disk.
    public static func kind(for id: String) -> NativeWidgetKind? {
        let name = normalized(id)
        if let exact = presetIDs[name] { return exact }
        for (preset, kind) in presetIDs where normalized(preset) == name { return kind }
        return nil
    }

    public static func kind(forPresetID id: String) -> NativeWidgetKind? { kind(for: id) }

    /// The server flattens ids (`WeatherNow-widget-index-jsx`), so the file path it reports is
    /// the reliable spelling; the id is still tried in case a caller only has that.
    public static func kind(for id: String, filePath: String?) -> NativeWidgetKind? {
        if let filePath, let kind = kind(for: filePath) { return kind }
        return kind(for: id)
    }

    /// `…/WeatherNow.widget/index.jsx` → `WeatherNow.widget`; `WeatherNow.jsx` → `WeatherNow`.
    static func normalized(_ id: String) -> String {
        var name = (id as NSString).lastPathComponent
        for suffix in [".jsx", ".js", ".coffee"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
            break
        }
        let parent = (id as NSString).deletingLastPathComponent
        if name == "index", parent.isEmpty == false {
            name = (parent as NSString).lastPathComponent
        }
        return name
    }
}

/// The aesthetic pack: one token set per kind, so a preset's look is not the same card tinted
/// differently. Values are sRGB hex plus the geometry the native cards use.
public struct NativeWidgetStyle: Equatable, Sendable {
    public var accentHex: String
    public var surfaceHex: String
    public var cornerRadius: Double
    public var usesBlur: Bool
    public var isDark: Bool

    public init(accentHex: String, surfaceHex: String, cornerRadius: Double, usesBlur: Bool, isDark: Bool) {
        self.accentHex = accentHex
        self.surfaceHex = surfaceHex
        self.cornerRadius = cornerRadius
        self.usesBlur = usesBlur
        self.isDark = isDark
    }

    public static func style(for kind: NativeWidgetKind) -> NativeWidgetStyle {
        switch kind {
        case .weather:
            return .init(accentHex: "#4EA8DE", surfaceHex: "#0E1A23", cornerRadius: 22, usesBlur: true, isDark: true)
        case .nowPlaying:
            return .init(accentHex: "#E05C86", surfaceHex: "#1A0F14", cornerRadius: 18, usesBlur: false, isDark: true)
        case .digitalClock:
            return .init(accentHex: "#C79A5B", surfaceHex: "#F6EFE4", cornerRadius: 12, usesBlur: false, isDark: false)
        case .calendar:
            return .init(accentHex: "#7A6BFF", surfaceHex: "#12101F", cornerRadius: 24, usesBlur: true, isDark: true)
        case .battery:
            return .init(accentHex: "#37C978", surfaceHex: "#0F1512", cornerRadius: 16, usesBlur: true, isDark: true)
        case .diskLoad:
            return .init(accentHex: "#F2A65A", surfaceHex: "#1A1510", cornerRadius: 16, usesBlur: false, isDark: true)
        case .dayProgress:
            return .init(accentHex: "#5B8DEF", surfaceHex: "#101318", cornerRadius: 14, usesBlur: true, isDark: true)
        case .lyrics:
            return .init(accentHex: "#B985FF", surfaceHex: "#150F1D", cornerRadius: 20, usesBlur: true, isDark: true)
        case .crypto:
            return .init(accentHex: "#F5C542", surfaceHex: "#16130A", cornerRadius: 14, usesBlur: false, isDark: true)
        case .quote:
            return .init(accentHex: "#9AA7B8", surfaceHex: "#111417", cornerRadius: 18, usesBlur: true, isDark: true)
        case .magic8Ball:
            return .init(accentHex: "#8E7CFF", surfaceHex: "#07060C", cornerRadius: 999, usesBlur: false, isDark: true)
        }
    }
}

/// Everything a native card may display, gathered once per tick.
public struct NativeWidgetData: Equatable, Sendable {
    public var cityName: String?
    public var temperatureCelsius: Double?
    public var condition: String?
    public var highCelsius: Double?
    public var lowCelsius: Double?
    public var trackTitle: String?
    public var artist: String?
    public var album: String?
    public var isPlaying: Bool
    public var nextEventTitle: String?
    public var nextEventStart: Date?
    public var batteryLevel: Double?
    public var cpuLoad: Double?
    public var diskFreeGigabytes: Double?
    public var quote: String?
    public var eightBallAnswer: String?
    public var lyricLine: String?
    public var cryptoPrice: String?

    public init(
        cityName: String? = nil,
        temperatureCelsius: Double? = nil,
        condition: String? = nil,
        highCelsius: Double? = nil,
        lowCelsius: Double? = nil,
        trackTitle: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        isPlaying: Bool = false,
        nextEventTitle: String? = nil,
        nextEventStart: Date? = nil,
        batteryLevel: Double? = nil,
        cpuLoad: Double? = nil,
        diskFreeGigabytes: Double? = nil,
        quote: String? = nil,
        eightBallAnswer: String? = nil,
        lyricLine: String? = nil,
        cryptoPrice: String? = nil
    ) {
        self.cityName = cityName
        self.temperatureCelsius = temperatureCelsius
        self.condition = condition
        self.highCelsius = highCelsius
        self.lowCelsius = lowCelsius
        self.trackTitle = trackTitle
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.nextEventTitle = nextEventTitle
        self.nextEventStart = nextEventStart
        self.batteryLevel = batteryLevel
        self.cpuLoad = cpuLoad
        self.diskFreeGigabytes = diskFreeGigabytes
        self.quote = quote
        self.eightBallAnswer = eightBallAnswer
        self.lyricLine = lyricLine
        self.cryptoPrice = cryptoPrice
    }

    /// The ambient block KatiKati publishes, plus what the host can measure locally.
    public static func from(
        shared: SharedData?,
        nextEvent: CalendarEventSnapshot? = nil,
        batteryLevel: Double? = nil,
        cpuLoad: Double? = nil,
        diskFreeGigabytes: Double? = nil
    ) -> NativeWidgetData {
        NativeWidgetData(
            cityName: shared?.weather?.place,
            temperatureCelsius: shared?.weather?.temperatureCelsius,
            condition: shared?.weather?.condition,
            trackTitle: shared?.nowPlaying?.title,
            artist: shared?.nowPlaying?.artist,
            album: shared?.nowPlaying?.album,
            isPlaying: shared?.nowPlaying?.isPlaying ?? false,
            nextEventTitle: nextEvent?.title,
            nextEventStart: nextEvent.map { Date(timeIntervalSince1970: $0.start) },
            batteryLevel: batteryLevel,
            cpuLoad: cpuLoad,
            diskFreeGigabytes: diskFreeGigabytes
        )
    }
}

/// What one card draws. Pure values so a test can assert the text without a window.
public enum NativeWidgetContent: Equatable, Sendable {
    case weather(city: String, temperature: String, condition: String, range: String)
    case nowPlaying(title: String, artist: String, isPlaying: Bool)
    case clock(time: String, date: String)
    case calendar(day: String, weekday: String, nextEvent: String, nextTime: String)
    case battery(percent: String, cpu: String, level: Double)
    case disk(free: String, load: String)
    case dayProgress(percent: String, fraction: Double, caption: String)
    case lyrics(line: String, artist: String)
    case crypto(price: String, caption: String)
    case quote(text: String, caption: String)
    case magic8Ball(answer: String)
}

public enum NativeWidgetModel {
    public static let placeholder = "—"

    /// Deterministic for a given (kind, data, date), which is what makes it testable.
    public static func content(
        for kind: NativeWidgetKind,
        data: NativeWidgetData,
        at date: Date,
        calendar: Calendar = .current
    ) -> NativeWidgetContent {
        switch kind {
        case .weather:
            let city = data.cityName.flatMap { $0.isEmpty ? nil : $0 } ?? "Weather"
            let temperature = data.temperatureCelsius.map { "\(Int($0.rounded()))°" } ?? placeholder
            let condition = data.condition.flatMap { $0.isEmpty ? nil : $0 } ?? placeholder
            var range = placeholder
            if let high = data.highCelsius, let low = data.lowCelsius {
                range = "H \(Int(high.rounded()))°  L \(Int(low.rounded()))°"
            }
            return .weather(city: city, temperature: temperature, condition: condition, range: range)

        case .nowPlaying:
            return .nowPlaying(
                title: data.trackTitle.flatMap { $0.isEmpty ? nil : $0 } ?? "Nothing playing",
                artist: data.artist ?? data.album ?? "",
                isPlaying: data.isPlaying
            )

        case .digitalClock:
            return .clock(
                time: date.formatted(.dateTime.hour().minute()),
                date: date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
            )

        case .calendar:
            return .calendar(
                day: date.formatted(.dateTime.day()),
                weekday: date.formatted(.dateTime.weekday(.wide)),
                nextEvent: data.nextEventTitle.flatMap { $0.isEmpty ? nil : $0 } ?? "No events",
                nextTime: data.nextEventStart.map { $0.formatted(.dateTime.hour().minute()) } ?? ""
            )

        case .battery:
            let level = max(0, min(1, data.batteryLevel ?? 0))
            return .battery(
                percent: data.batteryLevel.map { "\(Int((max(0, min(1, $0)) * 100).rounded()))%" } ?? placeholder,
                cpu: data.cpuLoad.map { "\(Int(($0 * 100).rounded()))%" } ?? placeholder,
                level: level
            )

        case .diskLoad:
            return .disk(
                free: data.diskFreeGigabytes.map { String(format: "%.1f GB free", $0) } ?? placeholder,
                load: data.cpuLoad.map { "\(Int(($0 * 100).rounded()))% busy" } ?? ""
            )

        case .dayProgress:
            let start = calendar.startOfDay(for: date)
            let fraction = max(0, min(1, date.timeIntervalSince(start) / 86_400))
            return .dayProgress(
                percent: "\(Int((fraction * 100).rounded()))%",
                fraction: fraction,
                caption: date.formatted(.dateTime.weekday(.wide))
            )

        case .lyrics:
            return .lyrics(
                line: data.lyricLine.flatMap { $0.isEmpty ? nil : $0 } ?? data.trackTitle ?? "No lyrics",
                artist: data.artist ?? ""
            )

        case .crypto:
            return .crypto(price: data.cryptoPrice ?? placeholder, caption: "BTC / USD")

        case .quote:
            return .quote(
                text: data.quote.flatMap { $0.isEmpty ? nil : $0 }
                    ?? "A widget a day keeps the blank desktop away.",
                caption: "Quote of the Day"
            )

        case .magic8Ball:
            return .magic8Ball(answer: data.eightBallAnswer ?? "Ask again later")
        }
    }
}

/// One native card's frame, in canvas points.
public struct NativeWidgetPlacement: Equatable, Sendable {
    public var kind: NativeWidgetKind
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(kind: NativeWidgetKind, x: Double, y: Double, width: Double, height: Double) {
        self.kind = kind
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Point size, kept as plain numbers so `WijetiCore` needs no platform graphics types.
public struct NativeWidgetSize: Equatable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public enum NativeWidgetLayout {
    public static let gap: Double = 16
    public static let margin: Double = 28

    /// Card size per kind — the density the JSX presets shipped with, kept so the native port
    /// does not change how much desktop a preset covers.
    public static func size(for kind: NativeWidgetKind) -> NativeWidgetSize {
        switch kind {
        case .weather: return NativeWidgetSize(width: 260, height: 150)
        case .nowPlaying: return NativeWidgetSize(width: 280, height: 130)
        case .digitalClock: return NativeWidgetSize(width: 240, height: 120)
        case .calendar: return NativeWidgetSize(width: 240, height: 180)
        case .battery: return NativeWidgetSize(width: 220, height: 120)
        case .diskLoad: return NativeWidgetSize(width: 220, height: 110)
        case .dayProgress: return NativeWidgetSize(width: 240, height: 100)
        case .lyrics: return NativeWidgetSize(width: 320, height: 120)
        case .crypto: return NativeWidgetSize(width: 200, height: 100)
        case .quote: return NativeWidgetSize(width: 320, height: 150)
        case .magic8Ball: return NativeWidgetSize(width: 160, height: 160)
        }
    }

    /// Two widgets in a forced stack step down by this much, so the stack reads as a stack.
    public static let stackCascade: Double = 18

    /// Places `kinds` inside `canvas` — which is already the dock-trimmed work area.
    ///
    /// `.spread` packs columns from the trailing edge, then uniformly scales the whole block when
    /// the cards do not fit, which keeps the two promises the old estimate-and-clamp broke: cards
    /// never intersect, and every card stays inside the canvas. `.stack` is the user forcing
    /// overlap: each card is anchored to the same trailing edge and cascades down, still inside.
    /// Stable for the same input, which is what the layout tests pin.
    public static func placements(
        for kinds: [NativeWidgetKind],
        canvas: NativeWidgetSize,
        overlap: WidgetOverlap = .spread
    ) -> [NativeWidgetPlacement] {
        guard !kinds.isEmpty else { return [] }
        let availableWidth = max(1, canvas.width - margin * 2)
        let availableHeight = max(1, canvas.height - margin * 2)

        if overlap == .stack {
            var stacked: [NativeWidgetPlacement] = []
            var offset = 0.0
            for kind in kinds {
                let card = size(for: kind)
                stacked.append(NativeWidgetPlacement(
                    kind: kind,
                    x: max(margin, canvas.width - margin - card.width),
                    y: margin + min(offset, max(0, availableHeight - card.height)),
                    width: card.width,
                    height: card.height
                ))
                offset += stackCascade
            }
            return stacked
        }

        // Greedy column pack into a virtual canvas as wide as it needs to be, then one uniform
        // scale to fit the real work area: uniform scaling preserves "no intersections" exactly.
        let columnWidth = kinds.map { size(for: $0).width }.max() ?? 0
        var virtual: [(kind: NativeWidgetKind, x: Double, y: Double, width: Double, height: Double)] = []
        var cursorX = 0.0
        var cursorY = 0.0
        for kind in kinds {
            let card = size(for: kind)
            if cursorY + card.height > availableHeight, cursorY > 0 {
                cursorX += columnWidth + gap
                cursorY = 0
            }
            virtual.append((kind, cursorX, cursorY, card.width, card.height))
            cursorY += card.height + gap
        }
        let neededWidth = virtual.map { $0.x + $0.width }.max() ?? 0
        let neededHeight = virtual.map { $0.y + $0.height }.max() ?? 0
        let scale = min(1, availableWidth / max(1, neededWidth), availableHeight / max(1, neededHeight))

        return virtual.map { item in
            // Right-align the block, then mirror each column's left edge into the work area.
            NativeWidgetPlacement(
                kind: item.kind,
                x: canvas.width - margin - (neededWidth - item.x) * scale,
                y: margin + item.y * scale,
                width: item.width * scale,
                height: item.height * scale
            )
        }
    }
}

/// Whether a screen/layer is drawn natively or has to keep the web page.
///
/// Native rendering owns the layer only when every widget that belongs there has a native
/// renderer. Mixed layers (a user-imported JSX widget next to a preset) keep the web page,
/// because the server page renders the whole layer and half of it cannot be replaced.
public enum NativeRenderPlan: Equatable, Sendable {
    case native(kinds: [NativeWidgetKind])
    /// At least one widget on this layer has no native renderer; the web page stays authoritative.
    case web(reason: String)
    case empty

    public static func plan(
        widgetIDs: [String],
        settings: (String) -> WidgetSettings,
        screen: Int,
        layer: WidgetLayerName
    ) -> NativeRenderPlan {
        plan(
            widgets: widgetIDs.map { (id: $0, path: nil) },
            settings: settings,
            screen: screen,
            layer: layer
        )
    }

    /// The form the host uses: the server reports a flattened id plus the file it discovered.
    public static func plan(
        widgets: [(id: String, path: String?)],
        settings: (String) -> WidgetSettings,
        screen: Int,
        layer: WidgetLayerName
    ) -> NativeRenderPlan {
        let visible = widgets.filter { widget in
            let s = settings(widget.id)
            return s.isVisible(onScreen: screen) && s.inBackground == (layer == .background)
        }
        guard !visible.isEmpty else { return .empty }
        var kinds: [NativeWidgetKind] = []
        for widget in visible.sorted(by: { $0.id < $1.id }) {
            guard let kind = NativeWidgetRouting.kind(for: widget.id, filePath: widget.path) else {
                return .web(reason: widget.path ?? widget.id)
            }
            kinds.append(kind)
        }
        return .native(kinds: kinds)
    }
}

/// Core cannot import AppKit, so the layer is named here and mapped to `WidgetLayer` by the host.
public enum WidgetLayerName: String, CaseIterable, Sendable {
    case background
    case foreground
}
