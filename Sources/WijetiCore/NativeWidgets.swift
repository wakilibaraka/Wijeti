import CoreGraphics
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
    /// A split-flap mechanical clock. Distinct from `digitalClock`, which belongs to Depth.
    case flipClock
    /// A single picture or a folder slideshow, framed without a card.
    case photo
    /// CPU, RAM, heaviest apps, storage, network and thermals in one readout.
    case systemTelemetry
    /// GPU utilization from the graphics driver, or an explicit unavailable state.
    case gpu
    /// Live download/upload throughput, measured from the interface counters.
    case networkSpeed
}

extension NativeWidgetKind {
    /// The inline card KatiKati's Notch can offer for this desktop widget, if any.
    public var inlineKind: InlineWidgetKind? {
        switch self {
        case .digitalClock, .flipClock: return .clock
        case .dayProgress: return .dayProgress
        default: return nil
        }
    }

    /// True for the one card that reads the graphics driver.
    ///
    /// This is the idle-cost switch the canvases consult: when no visible card returns true, no
    /// IOKit call is made at all, so a desktop without a GPU card does zero GPU sampling.
    public var samplesGPU: Bool { self == .gpu }

    /// Whether any of these kinds needs a GPU sample this tick.
    public static func requestsGPU(_ kinds: [NativeWidgetKind]) -> Bool {
        kinds.contains(where: \.samplesGPU)
    }

    /// True for the card that needs the full host telemetry read (process list, disk, fan,
    /// memory, thermal pressure, network and CPU deltas).
    public var samplesTelemetry: Bool { self == .systemTelemetry }

    /// Whether any of these kinds needs the full telemetry read this tick.
    public static func requestsTelemetry(_ kinds: [NativeWidgetKind]) -> Bool {
        kinds.contains(where: \.samplesTelemetry)
    }

    /// True for the card that needs live network throughput.
    public var samplesNetworkRate: Bool { self == .networkSpeed || self == .systemTelemetry }

    /// Whether any of these kinds needs an interface-counter read this tick.
    public static func requestsNetworkRate(_ kinds: [NativeWidgetKind]) -> Bool {
        kinds.contains(where: \.samplesNetworkRate)
    }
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
        "Magic8Ball.widget": .magic8Ball,
        "FlipClock.widget": .flipClock,
        "PhotoFrame.widget": .photo,
        "SystemTelemetry.widget": .systemTelemetry,
        "GPULoad.widget": .gpu,
        "NetworkSpeed.widget": .networkSpeed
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
    /// Opt-in glass treatment for a blurred surface: a brighter rim and a thinner tint. It is a
    /// variant of the existing frosted material, not a fourth surface style.
    public var usesGlass: Bool = false

    /// The inset every card shares. Kept here so the card views and the design tests read the
    /// same number instead of each spelling 14 or 16.
    public static let cardPadding: Double = 16
    /// The specular edge the glass variant draws, and the tint over its blur. Calibrated so the
    /// card still separates from a bright wallpaper without becoming a white slab.
    public static let glassRimAlpha: Double = 0.55
    public static let glassTintAlpha: Double = 0.28
    /// Opacity of body copy over the surface. Primary is near-solid ink; secondary still clears
    /// WCAG AA at the smallest caption size the cards use.
    public var primaryTextAlpha: Double { isDark ? 0.94 : 0.86 }
    public var secondaryTextAlpha: Double { isDark ? 0.70 : 0.62 }

    public init(accentHex: String, surfaceHex: String, cornerRadius: Double, usesBlur: Bool, isDark: Bool,
                usesGlass: Bool = false) {
        self.accentHex = accentHex
        self.surfaceHex = surfaceHex
        self.cornerRadius = cornerRadius
        self.usesBlur = usesBlur
        self.isDark = isDark
        self.usesGlass = usesGlass
    }

    // MARK: - Contrast

    /// WCAG 2.1 relative luminance for an sRGB hex colour.
    public static func relativeLuminance(hex: String) -> Double? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        func channel(_ byte: UInt32) -> Double {
            let c = Double(byte) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = channel((value >> 16) & 0xFF)
        let g = channel((value >> 8) & 0xFF)
        let b = channel(value & 0xFF)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// Contrast ratio of the accent ink against its own surface.
    public var accentContrast: Double {
        Self.contrast(foregroundHex: accentHex, backgroundHex: surfaceHex) ?? 0
    }

    /// Contrast of body text as it is painted: white or black at `alpha` over the surface.
    public func textContrast(alpha: Double) -> Double {
        guard let bg = Self.channels(hex: surfaceHex) else { return 0 }
        let ink: [Double] = isDark ? [1, 1, 1] : [0, 0, 0]
        let mixed = (0..<3).map { ink[$0] * alpha + bg[$0] * (1 - alpha) }
        return Self.contrast(foreground: mixed, background: bg)
    }

    public var primaryTextContrast: Double { textContrast(alpha: primaryTextAlpha) }
    public var secondaryTextContrast: Double { textContrast(alpha: secondaryTextAlpha) }

    public static func contrast(foregroundHex: String, backgroundHex: String) -> Double? {
        guard let fg = channels(hex: foregroundHex), let bg = channels(hex: backgroundHex) else { return nil }
        return contrast(foreground: fg, background: bg)
    }

    static func contrast(foreground: [Double], background: [Double]) -> Double {
        let fg = 0.2126 * linear(foreground[0]) + 0.7152 * linear(foreground[1]) + 0.0722 * linear(foreground[2])
        let bg = 0.2126 * linear(background[0]) + 0.7152 * linear(background[1]) + 0.0722 * linear(background[2])
        return (max(fg, bg) + 0.05) / (min(fg, bg) + 0.05)
    }

    static func channels(hex: String) -> [Double]? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return [Double((value >> 16) & 0xFF), Double((value >> 8) & 0xFF), Double(value & 0xFF)].map { $0 / 255 }
    }

    static func linear(_ c: Double) -> Double {
        c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    public static func style(for kind: NativeWidgetKind) -> NativeWidgetStyle {
        switch kind {
        case .weather:
            return .init(accentHex: "#4EA8DE", surfaceHex: "#0E1A23", cornerRadius: 22, usesBlur: true, isDark: true)
        case .nowPlaying:
            return .init(accentHex: "#E05C86", surfaceHex: "#1A0F14", cornerRadius: 18, usesBlur: false, isDark: true)
        case .digitalClock:
            // The date line uses this accent on the cream surface, so it is the deep end of the
            // brass ramp rather than the pale one, which measured 2.2:1 against #F6EFE4.
            return .init(accentHex: "#7A5A1E", surfaceHex: "#F6EFE4", cornerRadius: 12, usesBlur: false, isDark: false)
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
        case .flipClock:
            // Warm paper tiles on near-black: the mechanism reads, not the card.
            return .init(accentHex: "#E8E3D9", surfaceHex: "#121214", cornerRadius: 16, usesBlur: false, isDark: true)
        case .photo:
            // A frame, not a card: the picture supplies the colour.
            return .init(accentHex: "#C9A27E", surfaceHex: "#0B0B0D", cornerRadius: 22, usesBlur: false, isDark: true)
        case .systemTelemetry:
            return .init(accentHex: "#62D6C4", surfaceHex: "#0A1416", cornerRadius: 18, usesBlur: true, isDark: true)
        case .gpu:
            // A colder violet than the telemetry card's teal, so the two system readouts are
            // recognisable at a glance rather than being the same card twice.
            return .init(accentHex: "#A78BFA", surfaceHex: "#0D0A18", cornerRadius: 20, usesBlur: true, isDark: true)
        case .networkSpeed:
            // Signal blue: the one card that is about traffic rather than load.
            return .init(accentHex: "#5BC0FF", surfaceHex: "#08121B", cornerRadius: 16, usesBlur: true, isDark: true)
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
    /// The picture a Photo Frame draws, already resolved from a file or a folder slideshow.
    public var photoPath: String?
    public var photoCaption: String?
    public var ramUsedFraction: Double?
    public var topMemoryApps: [TopMemoryApp]
    public var diskTotalGigabytes: Double?
    public var networkDownBytesPerSecond: Double?
    public var networkUpBytesPerSecond: Double?
    public var thermalPressure: ThermalPressure
    public var fanRPM: Double?
    public var gpuUtilization: Double?
    /// False when the bundled media adapter is missing, which is what turns "nothing playing"
    /// into "the adapter is not there" instead of a card that lies.
    public var mediaAdapterAvailable: Bool
    /// One RAM reading per minute, oldest first, for the telemetry card's sparkline and peak.
    public var ramHistory: [Double]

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
        cryptoPrice: String? = nil,
        photoPath: String? = nil,
        photoCaption: String? = nil,
        ramUsedFraction: Double? = nil,
        topMemoryApps: [TopMemoryApp] = [],
        diskTotalGigabytes: Double? = nil,
        networkDownBytesPerSecond: Double? = nil,
        networkUpBytesPerSecond: Double? = nil,
        thermalPressure: ThermalPressure = .unknown,
        fanRPM: Double? = nil,
        gpuUtilization: Double? = nil,
        mediaAdapterAvailable: Bool = true,
        ramHistory: [Double] = []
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
        self.photoPath = photoPath
        self.photoCaption = photoCaption
        self.ramUsedFraction = ramUsedFraction
        self.topMemoryApps = topMemoryApps
        self.diskTotalGigabytes = diskTotalGigabytes
        self.networkDownBytesPerSecond = networkDownBytesPerSecond
        self.networkUpBytesPerSecond = networkUpBytesPerSecond
        self.thermalPressure = thermalPressure
        self.fanRPM = fanRPM
        self.gpuUtilization = gpuUtilization
        self.mediaAdapterAvailable = mediaAdapterAvailable
        self.ramHistory = ramHistory
    }

    /// The ambient block KatiKati publishes, plus what the host can measure locally.
    public static func from(
        shared: SharedData?,
        nextEvent: CalendarEventSnapshot? = nil,
        batteryLevel: Double? = nil,
        cpuLoad: Double? = nil,
        diskFreeGigabytes: Double? = nil,
        telemetry: SystemTelemetryReading? = nil,
        photo: (path: String, caption: String)? = nil,
        mediaAdapterAvailable: Bool = true,
        ramHistory: [Double] = []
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
            cpuLoad: telemetry?.cpuLoad ?? cpuLoad,
            diskFreeGigabytes: telemetry?.diskFreeGigabytes ?? diskFreeGigabytes,
            photoPath: photo?.path,
            photoCaption: photo?.caption,
            ramUsedFraction: telemetry?.ramUsedFraction,
            topMemoryApps: telemetry?.topMemoryApps ?? [],
            diskTotalGigabytes: telemetry?.diskTotalGigabytes,
            networkDownBytesPerSecond: telemetry?.networkDownBytesPerSecond,
            networkUpBytesPerSecond: telemetry?.networkUpBytesPerSecond,
            thermalPressure: telemetry?.thermalPressure ?? .unknown,
            fanRPM: telemetry?.fanRPM,
            gpuUtilization: telemetry?.gpuUtilization,
            mediaAdapterAvailable: mediaAdapterAvailable,
            ramHistory: ramHistory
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
    case flipClock(hours: String, minutes: String, date: String, meridiem: String)
    case photo(path: String?, caption: String)
    case systemTelemetry(
        ram: String, ramFraction: Double, ramLevel: WidgetStressLevel,
        topApps: [String], cpu: String,
        disk: String, diskUsedFraction: Double, diskLevel: WidgetStressLevel,
        network: String, thermal: String, thermalLevel: WidgetStressLevel, fan: String?
    )
    case gpu(utilization: String, fraction: Double, level: WidgetStressLevel, caption: String)
    case networkSpeed(down: String, up: String, caption: String)
}

public enum NativeWidgetModel {
    public static let placeholder = "—"

    /// Deterministic for a given (kind, data, date), which is what makes it testable.
    /// Whether this Mac's own clock convention is 24-hour. Read from the locale's `j` template, so
    /// the flip clock agrees with the menu bar rather than always showing `14:05`.
    public static var prefers24HourClock: Bool {
        let template = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)
            ?? "H"
        return template.contains("H") || template.contains("k")
    }

    public static func content(
        for kind: NativeWidgetKind,
        data: NativeWidgetData,
        at date: Date,
        calendar: Calendar = .current,
        use24Hour: Bool? = nil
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
            // Five states, not one: a missing adapter, a closed player and an empty queue all
            // used to render identically as "Nothing playing".
            let title = data.trackTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let state = NowPlayingState.resolve(
                snapshot: title.isEmpty ? nil : NowPlayingSnapshot(
                    title: title, artist: data.artist, album: data.album, isPlaying: data.isPlaying
                ),
                adapterAvailable: data.mediaAdapterAvailable
            )
            return .nowPlaying(
                title: state.snapshot?.title ?? state.emptyTitle ?? "Nothing playing",
                artist: state.snapshot?.artist ?? state.hint ?? "",
                isPlaying: state.isPlaying
            )

        case .digitalClock:
            let time = use24Hour.map { use24Hour in
                let formatter = DateFormatter()
                formatter.dateFormat = use24Hour ? "HH:mm" : "h:mm a"
                return formatter.string(from: date)
            } ?? date.formatted(.dateTime.hour().minute())
            return .clock(
                time: time,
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

        case .flipClock:
            let hour24 = use24Hour ?? prefers24HourClock
            let rawHour = calendar.component(.hour, from: date)
            var hour = rawHour
            var meridiem = ""
            if !hour24 {
                meridiem = rawHour < 12 ? "AM" : "PM"
                hour = rawHour % 12
                if hour == 0 { hour = 12 }
            }
            return .flipClock(
                hours: String(format: "%02d", hour),
                minutes: String(format: "%02d", calendar.component(.minute, from: date)),
                date: date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
                meridiem: meridiem
            )

        case .photo:
            return .photo(path: data.photoPath, caption: data.photoCaption ?? "")

        case .systemTelemetry:
            let ramFraction = min(max(data.ramUsedFraction ?? 0, 0), 1)
            let freeFraction: Double? = {
                guard let free = data.diskFreeGigabytes,
                      let total = data.diskTotalGigabytes, total > 0 else { return nil }
                return min(max(free / total, 0), 1)
            }()
            let diskUsedFraction = freeFraction.map { min(max(1 - $0, 0), 1) } ?? 0
            let topApps = data.topMemoryApps
                .sorted { $0.bytes > $1.bytes }
                .prefix(3)
                .map { "\($0.name) · \(TelemetryFormat.bytes($0.bytes))" }
            let diskText: String = {
                guard let free = data.diskFreeGigabytes else { return TelemetryPlaceholder.missing }
                return "\(TelemetryFormat.gigabytes(free)) free"
            }()
            return .systemTelemetry(
                ram: TelemetryFormat.percent(data.ramUsedFraction),
                ramFraction: ramFraction,
                ramLevel: TelemetryThresholds.ramLevel(data.ramUsedFraction),
                topApps: Array(topApps),
                cpu: data.cpuLoad.map { TelemetryFormat.percent($0) } ?? TelemetryPlaceholder.missing,
                disk: diskText,
                diskUsedFraction: diskUsedFraction,
                diskLevel: TelemetryThresholds.diskLevel(freeFraction: freeFraction),
                network: TelemetryFormat.network(
                    down: data.networkDownBytesPerSecond,
                    up: data.networkUpBytesPerSecond
                ),
                thermal: data.thermalPressure.title,
                thermalLevel: TelemetryThresholds.thermalLevel(data.thermalPressure),
                fan: TelemetryFormat.fan(data.fanRPM)
            )
        case .networkSpeed:
            // The first tick has no previous counter to subtract, so it says it is measuring
            // rather than printing a fabricated 0 B/s.
            guard data.networkDownBytesPerSecond != nil || data.networkUpBytesPerSecond != nil else {
                return .networkSpeed(down: placeholder, up: placeholder, caption: "Measuring…")
            }
            return .networkSpeed(
                down: TelemetryFormat.bytesPerSecond(data.networkDownBytesPerSecond),
                up: TelemetryFormat.bytesPerSecond(data.networkUpBytesPerSecond),
                caption: "Download · Upload"
            )
        case .gpu:
            guard let fraction = data.gpuUtilization, fraction.isFinite else {
                // The honest empty state: this Mac's driver exposes no utilization counter.
                return .gpu(utilization: placeholder, fraction: 0, level: .normal,
                            caption: "Unavailable on this Mac")
            }
            let clamped = min(max(fraction, 0), 1)
            return .gpu(
                utilization: TelemetryFormat.percent(clamped),
                fraction: clamped,
                level: TelemetryThresholds.gpuLevel(clamped),
                caption: "GPU utilization"
            )
        }
    }
}

/// One native card's frame, in canvas points.
public struct NativeWidgetPlacement: Equatable, Sendable {
    public var instance: WidgetInstance?
    public var id: String { instance?.id ?? kind.rawValue }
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

/// A rectangle on the canvas that cards must not cover, in the same top-left points the
/// placements use. The Depth clock publishes one so the calendar stops landing on the clock.
public struct NativeWidgetExclusion: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public func intersects(_ card: NativeWidgetPlacement) -> Bool {
        card.x < maxX && x < card.x + card.width && card.y < maxY && y < card.y + card.height
    }
}

public enum NativeWidgetLayout {
    public static let gap: Double = 16
    public static let margin: Double = 28
    /// The shortest band a column may be packed into when the clock splits the canvas.
    static let minimumBand: Double = 110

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
        case .flipClock: return NativeWidgetSize(width: 260, height: 150)
        case .photo: return NativeWidgetSize(width: 320, height: 220)
        case .systemTelemetry: return NativeWidgetSize(width: 280, height: 200)
        case .gpu: return NativeWidgetSize(width: 240, height: 140)
        case .networkSpeed: return NativeWidgetSize(width: 240, height: 130)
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
        overlap: WidgetOverlap = .spread,
        avoiding exclusion: NativeWidgetExclusion? = nil,
        avoidingZones zones: [CGRect] = []
    ) -> [NativeWidgetPlacement] {
        guard !kinds.isEmpty else { return [] }
        let availableWidth = max(1, canvas.width - margin * 2)

        if overlap == .stack {
            // A forced stack still starts below the clock rather than covering it; the cascade
            // itself is the user's choice about card-vs-card overlap.
            let band = band(for: exclusion, canvas: canvas)
            var stacked: [NativeWidgetPlacement] = []
            var offset = 0.0
            for kind in kinds {
                let card = size(for: kind)
                stacked.append(NativeWidgetPlacement(
                    kind: kind,
                    x: max(margin, canvas.width - margin - card.width),
                    y: band.top + min(offset, max(0, band.height - card.height)),
                    width: card.width,
                    height: card.height
                ))
                offset += stackCascade
            }
            return avoidingZones(stacked, zones: zones, canvas: canvas, exclusion: exclusion)
        }

        let band = band(for: exclusion, canvas: canvas)
        let availableHeight = max(1, band.height)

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

        let spread = virtual.map { item in
            // Right-align the block, then mirror each column's left edge into the work area.
            NativeWidgetPlacement(
                kind: item.kind,
                x: canvas.width - margin - (neededWidth - item.x) * scale,
                y: band.top + item.y * scale,
                width: item.width * scale,
                height: item.height * scale
            )
        }
        return avoidingZones(spread, zones: zones, canvas: canvas, exclusion: exclusion)
    }

    /// Moves cards off KatiKati desktop folder boxes (and the clock band) when zones are present.
    /// With no zones the established packing above is returned untouched, so existing layouts stay put.
    private static func avoidingZones(
        _ placements: [NativeWidgetPlacement],
        zones: [CGRect],
        canvas: NativeWidgetSize,
        exclusion: NativeWidgetExclusion?
    ) -> [NativeWidgetPlacement] {
        guard !zones.isEmpty else { return placements }
        var blocked = zones
        if let exclusion {
            blocked.append(CGRect(x: exclusion.x, y: exclusion.y, width: exclusion.width, height: exclusion.height))
        }
        let area = CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height)
        let candidates = placements.enumerated().map { index, placement in
            LayoutCandidate(
                id: "\(placement.kind.rawValue)-\(index)",
                size: CGSize(width: placement.width, height: placement.height),
                preferred: CGRect(x: placement.x, y: placement.y,
                                  width: placement.width, height: placement.height)
            )
        }
        let solution = WidgetLayoutSolver.solve(candidates: candidates, in: area, avoiding: blocked)
        return placements.enumerated().map { index, placement in
            guard let frame = solution.frames["\(placement.kind.rawValue)-\(index)"] else {
                return placement
            }
            return NativeWidgetPlacement(
                kind: placement.kind,
                x: Double(frame.minX), y: Double(frame.minY),
                width: Double(frame.width), height: Double(frame.height)
            )
        }
    }
    /// The vertical strip cards may occupy once the clock is accounted for.
    ///
    /// The clock sits in the top band, so the usual answer is "below it". When that leaves too
    /// little room for any card — a very tall clock, a short work area — the strip above the
    /// clock is used instead. If neither side is usable the layout keeps the band below the
    /// clock and scales the cards down into it, which still never covers the clock.
    static func band(for exclusion: NativeWidgetExclusion?, canvas: NativeWidgetSize) -> (top: Double, height: Double) {
        let full = (top: margin, height: max(1, canvas.height - margin * 2))
        guard let clock = exclusion, clock.width > 0, clock.height > 0,
              clock.maxX > 0, clock.x < canvas.width, clock.maxY > 0, clock.y < canvas.height
        else { return full }
        let belowTop = clock.maxY + gap
        let belowHeight = canvas.height - margin - belowTop
        if belowHeight >= minimumBand { return (belowTop, belowHeight) }
        let aboveHeight = clock.y - gap - margin
        if aboveHeight >= minimumBand { return (margin, aboveHeight) }
        return (belowTop, max(1, belowHeight))
    }
}

/// Whether a screen/layer is drawn natively or has to keep the web page.
///
/// Native rendering owns the layer only when every widget that belongs there has a native
/// renderer. Mixed layers (a user-imported JSX widget next to a preset) keep the web page,
/// because the server page renders the whole layer and half of it cannot be replaced.
public enum NativeRenderPlan: Equatable, Sendable {
    case native(kinds: [NativeWidgetKind])
    /// Some widgets render natively and the rest stay on the page. The page is told which
    /// elements the native canvas already draws so it hides them, instead of sending the whole
    /// layer to the web page as it used to.
    case mixed(kinds: [NativeWidgetKind], web: [String])
    /// No widget on this layer has a native renderer; the page draws all of them.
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

    public static func plan(
        widgets: [(id: String, path: String?)],
        settings: (String) -> WidgetSettings,
        screen: Int,
        layer: WidgetLayerName
    ) -> NativeRenderPlan {
        switch instancePlan(widgets: widgets, settings: settings, screen: screen, layer: layer) {
        case .native(let items): return .native(kinds: items.map(\.kind))
        case .mixed(let items, let web): return .mixed(kinds: items.map(\.kind), web: web)
        case .web(let reason): return .web(reason: reason)
        case .empty: return .empty
        }
    }

    public enum InstancePlan {
        case native([WidgetInstance])
        case mixed(native: [WidgetInstance], web: [String])
        case web(reason: String)
        case empty
    }

    public static func instancePlan(
        widgets: [(id: String, path: String?)],
        settings: (String) -> WidgetSettings,
        screen: Int,
        layer: WidgetLayerName
    ) -> InstancePlan {
        let visible = widgets.filter { widget in
            let s = settings(widget.id)
            return s.isVisible(onScreen: screen) && s.inBackground == (layer == .background)
        }
        guard !visible.isEmpty else { return .empty }
        var items: [WidgetInstance] = []
        var web: [String] = []
        for widget in visible.sorted(by: { $0.id < $1.id }) {
            guard let kind = NativeWidgetRouting.kind(for: widget.id, filePath: widget.path) else {
                web.append(widget.path ?? widget.id)
                continue
            }
            items.append(WidgetInstance(kind: kind, sourceWidgetID: widget.id))
        }
        if items.isEmpty, let first = web.first { return .web(reason: first) }
        if web.isEmpty { return .native(items) }
        return .mixed(native: items, web: web)
    }
}

/// Core cannot import AppKit, so the layer is named here and mapped to `WidgetLayer` by the host.
public enum WidgetLayerName: String, CaseIterable, Sendable {
    case background
    case foreground
}
