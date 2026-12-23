import AppKit
import CoreLocation
import IOKit.ps
import SwiftUI
import WijetiCore

/// The native widget runtime: SwiftUI cards for every kind `PresetCatalog` ships, positioned by
/// `NativeWidgetLayout` and fed by the same bridge block the wallpaper and lock surfaces read.

public struct NativeWidgetCardView: View {
    let kind: NativeWidgetKind
    let content: NativeWidgetContent
    let style: NativeWidgetStyle
    let fontChoice: String?
    let isBorderless: Bool
    let telemetryRows: [TelemetryRow]?
    let ramHistory: [Double]

    public init(kind: NativeWidgetKind, content: NativeWidgetContent, style: NativeWidgetStyle, fontChoice: String? = nil, isBorderless: Bool = false,
                telemetryRows: [TelemetryRow]? = nil, ramHistory: [Double] = []) {
        self.kind = kind
        self.content = content
        self.style = style
        self.fontChoice = fontChoice
        self.isBorderless = isBorderless
        self.telemetryRows = telemetryRows
        self.ramHistory = ramHistory
    }

    private func font(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        let selected: Font.Design
        switch fontChoice {
        case "Rounded": selected = .rounded
        case "Monospaced": selected = .monospaced
        case "Serif": selected = .serif
        default: selected = design
        }
        return .system(size: size, weight: weight, design: selected)
    }

    private var accent: Color { Color(wijetiHex: style.accentHex) }
    // Ink opacities come from the style so the contrast tests measure what the cards paint.
    private var primary: Color { style.isDark ? .white.opacity(style.primaryTextAlpha) : .black.opacity(style.primaryTextAlpha) }
    private var secondary: Color { style.isDark ? .white.opacity(style.secondaryTextAlpha) : .black.opacity(style.secondaryTextAlpha) }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
    }

    /// A Photo Frame is a frame, not a card: the picture goes edge to edge and every other kind is
    /// inset. One flag here keeps the surface, clipping and border shared.
    private var fillsCard: Bool {
        if case .photo = content { return true }
        return false
    }

    public var body: some View {
        cardContent
            .padding(fillsCard ? 0 : NativeWidgetStyle.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(surface)
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(accent.opacity(isBorderless ? 0 : (fillsCard ? 0.12 : 0.22)), lineWidth: 1)
            )
    }

    @ViewBuilder
    private var surface: some View {
        if isBorderless {
            Color.clear
        } else if style.usesBlur {
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                Color(wijetiHex: style.surfaceHex)
                    .opacity(style.usesGlass ? NativeWidgetStyle.glassTintAlpha : 0.55)
                if style.usesGlass {
                    // The specular edge is what reads as glass over a bright picture; the blur
                    // alone looks like every other frosted card.
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(NativeWidgetStyle.glassRimAlpha),
                                Color.white.opacity(0.06),
                            ],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                }
            }
        } else {
            Color(wijetiHex: style.surfaceHex)
        }
    }

    @ViewBuilder
    private var cardContent: some View {
        switch content {
        case let .weather(city, temperature, condition, range):
            VStack(alignment: .leading, spacing: 4) {
                Text(city).font(font(size: 12, weight: .semibold)).foregroundStyle(secondary)
                Text(temperature).font(font(size: 40, weight: .light, design: .rounded)).foregroundStyle(primary)
                Text(condition).font(font(size: 12)).foregroundStyle(accent)
                Text(range).font(font(size: 10)).foregroundStyle(secondary)
            }
        case let .nowPlaying(title, artist, isPlaying):
            HStack(spacing: 12) {
                Circle().fill(accent.opacity(0.85)).frame(width: 34, height: 34)
                    .overlay(Image(systemName: isPlaying ? "play.fill" : "pause.fill")
                        .font(font(size: 12, weight: .bold)).foregroundStyle(.black.opacity(0.7)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(font(size: 13, weight: .semibold)).foregroundStyle(primary).lineLimit(1)
                    Text(artist).font(font(size: 11)).foregroundStyle(secondary).lineLimit(1)
                }
            }
        case let .clock(time, date):
            VStack(alignment: .leading, spacing: 2) {
                Text(time).font(font(size: 38, weight: .semibold, design: .rounded)).foregroundStyle(primary)
                Text(date).font(font(size: 11, weight: .medium)).foregroundStyle(accent)
            }
        case let .calendar(day, weekday, nextEvent, nextTime):
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 0) {
                    Text(String(weekday.prefix(3)).uppercased())
                        .font(font(size: 9, weight: .bold)).foregroundStyle(accent)
                    Text(day).font(font(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(primary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(nextEvent).font(font(size: 11, weight: .semibold)).foregroundStyle(primary).lineLimit(2)
                    if !nextTime.isEmpty {
                        Text(nextTime).font(font(size: 10)).foregroundStyle(secondary)
                    }
                }
            }
        case let .battery(percent, cpu, level):
            VStack(alignment: .leading, spacing: 6) {
                Text(percent).font(font(size: 24, weight: .semibold, design: .rounded)).foregroundStyle(primary)
                ProgressView(value: level).tint(accent).frame(width: 120)
                Text("CPU \(cpu)").font(font(size: 10)).foregroundStyle(secondary)
            }
        case let .disk(free, load):
            VStack(alignment: .leading, spacing: 4) {
                Text(free).font(font(size: 15, weight: .semibold)).foregroundStyle(primary)
                Text(load).font(font(size: 10)).foregroundStyle(secondary)
            }
        case let .dayProgress(percent, fraction, caption):
            VStack(alignment: .leading, spacing: 6) {
                Text(percent).font(font(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(primary)
                ProgressView(value: fraction).tint(accent).frame(width: 150)
                Text(caption).font(font(size: 10)).foregroundStyle(secondary)
            }
        case let .lyrics(line, artist):
            VStack(alignment: .leading, spacing: 4) {
                Text(line).font(font(size: 13, weight: .medium)).italic().foregroundStyle(primary).lineLimit(2)
                Text(artist).font(font(size: 10)).foregroundStyle(secondary)
            }
        case let .crypto(price, caption):
            VStack(alignment: .leading, spacing: 2) {
                Text(price).font(font(size: 22, weight: .semibold, design: .monospaced)).foregroundStyle(accent)
                Text(caption).font(font(size: 10)).foregroundStyle(secondary)
            }
        case let .quote(text, caption):
            VStack(alignment: .leading, spacing: 6) {
                Text("“\(text)”").font(font(size: 12, weight: .medium, design: .serif))
                    .foregroundStyle(primary).lineLimit(4)
                Text(caption).font(font(size: 9)).foregroundStyle(secondary)
            }
        case let .magic8Ball(answer):
            VStack(spacing: 6) {
                Circle().fill(Color.black).frame(width: 70, height: 70)
                    .overlay(Circle().fill(accent.opacity(0.35)).frame(width: 26, height: 26))
                Text(answer).font(font(size: 10, weight: .medium)).foregroundStyle(primary)
                    .multilineTextAlignment(.center).lineLimit(3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case let .flipClock(hours, minutes, date, meridiem):
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 5) {
                    flipTile(hours)
                    Text(":")
                        .font(font(size: 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(secondary)
                    flipTile(minutes)
                    if !meridiem.isEmpty {
                        Text(meridiem)
                            .font(font(size: 10, weight: .semibold))
                            .foregroundStyle(secondary)
                            .padding(.leading, 2)
                    }
                }
                Text(date)
                    .font(font(size: 11, weight: .medium))
                    .foregroundStyle(accent)
            }

        case let .photo(path, caption):
            photoFrame(path: path, caption: caption)

        case let .systemTelemetry(ram, ramFraction, ramLevel, topApps, cpu, disk,
                                  diskUsedFraction, diskLevel, network, thermal, thermalLevel, fan):
            telemetryCard(
                ram: ram, ramFraction: ramFraction, ramLevel: ramLevel, topApps: topApps,
                cpu: cpu, disk: disk, diskUsedFraction: diskUsedFraction, diskLevel: diskLevel,
                network: network, thermal: thermal, thermalLevel: thermalLevel, fan: fan,
                telemetryRows: telemetryRows, history: ramHistory
            )
        case let .gpu(utilization, fraction, level, caption):
            gpuCard(utilization: utilization, fraction: fraction, level: level, caption: caption)
        case let .networkSpeed(down, up, caption):
            networkCard(down: down, up: up, caption: caption)
        }
    }

    // MARK: - Flip Clock

    /// One split-flap tile: the seam across the middle is what makes the digits read as a flap
    /// rather than a number in a box. The numeric transition makes the change of minute a flip.
    private func flipTile(_ text: String) -> some View {
        Text(text)
            .font(font(size: 32, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(primary)
            .contentTransition(.numericText())
            .frame(width: 70, height: 52)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                Rectangle().fill(Color.black.opacity(0.45)).frame(height: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(accent.opacity(0.18), lineWidth: 1)
            )
            .animation(.snappy(duration: 0.28), value: text)
    }

    // MARK: - Photo Frame

    @ViewBuilder
    private func photoFrame(path: String?, caption: String) -> some View {
        ZStack(alignment: .bottomLeading) {
            if let path, let image = PhotoFrameProvider.image(
                forPath: path, maxPixelSize: CGSize(width: 640, height: 440)
            ) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "photo")
                        .font(font(size: 22, weight: .light))
                    Text("Choose a photo")
                        .font(font(size: 10))
                }
                .foregroundStyle(secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if !caption.isEmpty {
                Text(caption)
                    .font(font(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        LinearGradient(
                            colors: [.black.opacity(0), .black.opacity(0.55)],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - System Telemetry

    /// The worst of the three rows, so one badge can speak for the card.
    private func worstLevel(
        _ ram: WidgetStressLevel, _ disk: WidgetStressLevel, _ thermal: WidgetStressLevel
    ) -> WidgetStressLevel {
        max(ram, max(disk, thermal))
    }

    @ViewBuilder
    private func telemetryCard(
        ram: String, ramFraction: Double, ramLevel: WidgetStressLevel,
        topApps: [String], cpu: String,
        disk: String, diskUsedFraction: Double, diskLevel: WidgetStressLevel,
        network: String, thermal: String, thermalLevel: WidgetStressLevel, fan: String?,
        telemetryRows: [TelemetryRow]?, history: [Double]
    ) -> some View {
        let worst = worstLevel(ramLevel, diskLevel, thermalLevel)
        let available = TelemetryRow.availableRows(
            hasRAM: true,
            hasTopApps: !topApps.isEmpty,
            hasCPU: true,
            hasDisk: true,
            hasNetwork: network != TelemetryFormat.network(down: nil, up: nil),
            hasThermal: thermal != TelemetryPlaceholder.missing,
            hasFan: fan != nil
        )
        let rows = Set(TelemetryRow.visibleRows(configured: telemetryRows, available: available))
        let sparkCaption = TelemetryHistorySummary.caption(history: history)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text("SYSTEM")
                    .font(font(size: 9, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(secondary)
                Spacer(minLength: 2)
                if let sparkCaption {
                    telemetrySparkline(history: history, tint: tint(for: ramLevel))
                    Text(sparkCaption)
                        .font(font(size: 8.5, weight: .medium))
                        .foregroundStyle(secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                if worst != .normal {
                    Circle()
                        .fill(tint(for: worst))
                        .frame(width: 6, height: 6)
                }
            }

            if rows.contains(.ram) {
                telemetryRow(label: "RAM", value: ram, level: ramLevel)
                ProgressView(value: ramFraction)
                    .tint(tint(for: ramLevel))
                    .frame(height: 3)
            }
            if rows.contains(.topApps) {
                ForEach(topApps, id: \.self) { app in
                    Text(app)
                        .font(font(size: 9.5))
                        .foregroundStyle(secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            if rows.contains(.cpu) || rows.contains(.disk) {
                Divider().overlay(accent.opacity(0.15))
                HStack(spacing: 12) {
                    if rows.contains(.cpu) {
                        telemetryRow(label: "CPU", value: cpu, level: .normal)
                    }
                    if rows.contains(.disk) {
                        telemetryRow(label: "SSD", value: disk, level: diskLevel)
                    }
                }
            }
            if rows.contains(.disk) {
                ProgressView(value: diskUsedFraction)
                    .tint(tint(for: diskLevel))
                    .frame(height: 3)
            }
            if rows.contains(.network) {
                Text(network)
                    .font(font(size: 9.5, design: .monospaced))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
            }
            if rows.contains(.thermal) || rows.contains(.fan) {
                HStack(spacing: 8) {
                    if rows.contains(.thermal) {
                        telemetryRow(label: "Thermal", value: thermal, level: thermalLevel)
                    }
                    Spacer(minLength: 4)
                    if rows.contains(.fan), let fan {
                        Text(fan)
                            .font(font(size: 9.5))
                            .foregroundStyle(secondary)
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    /// A tiny trend line for the RAM history, drawn in the header so the card keeps its height.
    private func telemetrySparkline(history: [Double], tint: Color) -> some View {
        let values = Array(history.suffix(60))
        return GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let stepX = values.count > 1 ? width / CGFloat(values.count - 1) : width
            Path { path in
                for (index, value) in values.enumerated() {
                    let x = CGFloat(index) * stepX
                    let y = height - CGFloat(min(max(value, 0), 1)) * height
                    if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
                    else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(tint.opacity(0.85), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 42, height: 11)
    }

    /// The GPU card: one big number, a sweep when it is moving, and the reason there is no
    /// number when the driver exposes none.
    @ViewBuilder
    private func gpuCard(
        utilization: String, fraction: Double, level: WidgetStressLevel, caption: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("GPU")
                    .font(font(size: 9, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(secondary)
                Spacer(minLength: 4)
                Circle()
                    .fill(tint(for: level))
                    .frame(width: 6, height: 6)
                    .opacity(level == .normal ? 0 : 1)
            }
            Text(utilization)
                .font(font(size: 34, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint(for: level))
            if fraction > 0 {
                ProgressView(value: fraction)
                    .tint(accent)
                    .frame(height: 3)
            }
            Text(caption)
                .font(font(size: 9.5))
                .foregroundStyle(secondary)
                .lineLimit(2)
        }
    }

    /// The Network card: the two directions as equal partners, because an upload-only backup is
    /// as much a network event as a download.
    @ViewBuilder
    private func networkCard(down: String, up: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("NETWORK")
                    .font(font(size: 9, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(secondary)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.arrow.down")
                    .font(font(size: 9, weight: .semibold))
                    .foregroundStyle(accent.opacity(0.7))
            }
            networkRow(symbol: "arrow.down", value: down)
            networkRow(symbol: "arrow.up", value: up)
            Text(caption)
                .font(font(size: 9.5))
                .foregroundStyle(secondary)
                .lineLimit(1)
        }
    }

    private func networkRow(symbol: String, value: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(font(size: 10, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 12)
            Text(value)
                .font(font(size: 20, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private func telemetryRow(label: String, value: String, level: WidgetStressLevel) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(font(size: 9.5, weight: .medium))
                .foregroundStyle(secondary)
            Text(value)
                .font(font(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint(for: level))
        }
    }

    /// Amber and red are the whole warning language: the number keeps its place, only its colour
    /// changes, so a glance down the rail still reads as a row of numbers.
    private func tint(for level: WidgetStressLevel) -> Color {
        switch level {
        case .normal: return primary
        case .warning: return Color(red: 0.98, green: 0.68, blue: 0.28)
        case .critical: return Color(red: 0.96, green: 0.36, blue: 0.34)
        }
    }
}

/// The canvas's changing state, kept in one observable object.
///
/// The canvas used to be rebuilt by assigning a whole new `rootView` every second. That re-created
/// every card — including its `NSVisualEffectView` blur — which is what read as flicker. With the
/// state in an `ObservableObject` the hosting view is built once and only the values change.
public final class NativeWidgetCanvasModel: ObservableObject {
    @Published var placements: [NativeWidgetPlacement]
    @Published var data: NativeWidgetData
    @Published var date: Date
    @Published var geometries: [String: WidgetGeometry]

    public init(placements: [NativeWidgetPlacement] = [], data: NativeWidgetData = NativeWidgetData(),
                date: Date = Date(), geometries: [String: WidgetGeometry] = [:]) {
        self.placements = placements
        self.data = data
        self.date = date
        self.geometries = geometries
    }
}

/// The whole canvas for one screen and layer: cards at their layout offsets, one shared tick.
public struct NativeWidgetCanvasView: View {
    @ObservedObject var model: NativeWidgetCanvasModel

    public init(model: NativeWidgetCanvasModel) {
        self.model = model
    }

    /// Snapshot/test convenience: one immutable model per render.
    public init(placements: [NativeWidgetPlacement], data: NativeWidgetData, date: Date,
                geometries: [String: WidgetGeometry] = [:]) {
        model = NativeWidgetCanvasModel(
            placements: placements, data: data, date: date, geometries: geometries
        )
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(model.placements, id: \.id) { placement in
                let geometry = model.geometries[placement.id]
                let width = geometry?.width ?? placement.width
                let height = geometry?.height ?? placement.height
                let x = geometry?.x ?? placement.x
                let y = geometry?.y ?? placement.y
                card(for: placement)
                .opacity(min(1, max(0.1, placement.instance?.style?.opacity ?? 1)))
                .frame(width: width, height: height)
                .scaleEffect(geometry?.contentScale ?? 1, anchor: .topLeading)
                .offset(x: x, y: y)
                .zIndex(Double(geometry?.zIndex ?? 0))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private func card(for placement: NativeWidgetPlacement) -> some View {
        let data = model.data
        let date = model.date
        let instance = placement.instance
        var style = NativeWidgetStyle.style(for: placement.kind)
        if let accent = instance?.style?.accentHex { style.accentHex = accent }
        switch instance?.style?.surface {
        case .borderless:
            style.surfaceHex = "#000000"
            style.usesBlur = false
        case .frosted:
            style.usesBlur = true
            style.usesGlass = instance?.style?.glass == true
        case .obsidian:
            style.surfaceHex = "#15151B"
            style.usesBlur = false
            style.isDark = true
        case nil:
            break
        }
        var cardData = data
        if placement.kind == .photo, instance?.photoSource != nil || instance?.refreshInterval != nil {
            let interval = instance?.refreshInterval ?? PhotoFrameProvider.slideshowInterval
            let photo = PhotoFrameProvider.resolve(
                source: instance?.photoSource ?? PhotoFrameProvider.configuredSource(),
                at: date, interval: min(120, max(1, interval))
            )
            cardData.photoPath = photo?.path
            cardData.photoCaption = photo?.caption
        }
        let content = NativeWidgetModel.content(for: placement.kind, data: cardData, at: date,
                                                use24Hour: instance?.use24Hour)
        return Group {
            if placement.kind == .weather,
               let city = instance?.city?.trimmingCharacters(in: .whitespacesAndNewlines), !city.isEmpty {
                InstanceWeatherCard(city: city, interval: instance?.refreshInterval ?? 1800,
                                    style: style, visualStyle: instance?.style)
            } else {
                NativeWidgetCardView(kind: placement.kind, content: content, style: style,
                                     fontChoice: instance?.style?.font,
                                     isBorderless: instance?.style?.surface == .borderless,
                                     telemetryRows: instance?.telemetryRows,
                                     ramHistory: data.ramHistory)
            }
        }
    }

}

private struct InstanceWeatherCard: View {
    let city: String
    let interval: TimeInterval
    let style: NativeWidgetStyle
    let visualStyle: WidgetVisualStyle?
    @State private var temperature: Double?

    var body: some View {
        var data = NativeWidgetData()
        data.cityName = city
        data.temperatureCelsius = temperature
        return NativeWidgetCardView(kind: .weather, content: NativeWidgetModel.content(for: .weather, data: data, at: Date()),
                                    style: style, fontChoice: visualStyle?.font,
                                    isBorderless: visualStyle?.surface == .borderless)
            .task(id: "\(city)|\(interval)") {
                temperature = nil
                let geocoder = CLGeocoder()
                let delay = interval.isFinite ? min(3600, max(300, interval)) : 1800
                var url: URL?
                while !Task.isCancelled {
                    if url == nil,
                       let location = (try? await geocoder.geocodeAddressString(city))?.first?.location {
                        url = MenuBarWeatherProvider.temperatureURL(
                            latitude: String(location.coordinate.latitude), longitude: String(location.coordinate.longitude)
                        )
                    }
                    if let url {
                        let result = try? await URLSession.shared.data(from: url)
                        guard !Task.isCancelled else { return }
                        temperature = MenuBarWeatherProvider.temperature(from: result?.0)
                    }
                    try? await Task.sleep(for: .seconds(delay))
                }
            }
    }
}

/// Owns one canvas surface: an `NSHostingView` plus the bridge read, gated sampling and a
/// publish-only-when-changed redraw.
@MainActor
public final class NativeWidgetCanvasController {
    public let view: NSView
    private let bridge: BridgeHost
    private var timer: Timer?
    private var floatingWindow: DesktopWindow?
    var onFloatingFrame: (() -> CGRect?)?
    var floatingAlpha: CGFloat = 1 {
        didSet { floatingWindow?.alphaValue = floatingAlpha }
    }
    /// Where the cards ended up, in canvas points from the work area's top-left. The coordinator
    /// publishes these to the bridge; the layout tests pin the same values.
    public private(set) var placements: [NativeWidgetPlacement] = []
    /// The size `placements` were computed for, so a resized window can be told apart from a
    /// policy change without recomputing the layout.
    public private(set) var canvas: NativeWidgetSize = NativeWidgetSize(width: 1440, height: 900)
    /// The Depth clock band this layer keeps cards out of, if the host had one at present time.
    public private(set) var avoidance: NativeWidgetExclusion?
    /// Free-floating desktop box rects (canvas-local, top-left) the cards stay clear of.
    public private(set) var avoidanceZones: [CGRect] = []
    private let model = NativeWidgetCanvasModel()
    private let hosting: NSHostingView<NativeWidgetCanvasView>
    private var data: NativeWidgetData
    private var date: Date
    private let permissionProbe: PermissionProbe
    private let dataSources = DataSourceSettings()
    private var permissionSpecsByPlacement: [String: String] = [:]
    private var permissionTitles: [String: String] = [:]
    private var permissionPanels: [String: NSPanel] = [:]
    private var permissionTargets: [String: PermissionButtonTarget] = [:]
    private var requestedPermissionIDs: Set<String> = []
    private var didRefreshPermissions = false
    private var locationFillInFlight = false
    /// Each canvas owns its samplers: CPU and network rates are deltas, and two displays sharing
    /// a baseline would read each other's interval as zero.
    private let telemetryProvider = SystemTelemetryProvider()
    private let fallbackCPU = CPUSampler()
    private var lastSampleAt: Date?
    private var ramHistory = TelemetryMinuteHistory()
    private var alertTrackers: [String: TelemetryCriticalAlertTracker] = [:]
    private var lastPublishedState: PublishedState?
    /// Number of times observable canvas state was published; tests read this to prove an
    /// unchanged tick does not redraw the cards.
    private(set) var publishCount = 0

    private struct PublishedState: Equatable {
        var placements: [NativeWidgetPlacement]
        var data: NativeWidgetData
        var geometries: [String: WidgetGeometry]
        var minute: Int
        var photos: [String: String]
    }

    private(set) var sourceWidgetIDs: Set<String> = []
    private(set) public var instances: [WidgetInstance] = []
    public var kinds: [NativeWidgetKind] { instances.map(\.kind) }
    /// False when the bundled MediaRemote adapter is absent, so the Now Playing card says so
    /// instead of claiming nothing is playing. Checked once: the bundle does not change at runtime.
    private let mediaAdapterAvailable = NowPlayingProbe.adapterAvailable(bundle: .main)
    /// Only a GPU card pays for the IOKit read, which is what keeps an idle desktop free of it.
    private var needsGPU: Bool { NativeWidgetKind.requestsGPU(kinds) }
    /// Persisted frames for the kinds on this canvas, applied over the layout defaults.
    public private(set) var geometries: [String: WidgetGeometry] = [:]

    /// Frames actually on screen, for the layout editor's hit testing.
    public var frames: [String: CGRect] {
        var result: [String: CGRect] = [:]
        for placement in placements {
            if let geometry = geometries[placement.id] {
                result[placement.id] = geometry.frame
            } else {
                result[placement.id] = CGRect(
                    x: placement.x, y: placement.y,
                    width: placement.width, height: placement.height
                )
            }
        }
        return result
    }

    public init(
        bridge: BridgeHost = BridgeHost(),
        date: Date = Date(),
        permissionProbe: PermissionProbe? = nil
    ) {
        self.bridge = bridge
        self.date = date
        self.permissionProbe = permissionProbe ?? PermissionProbe()
        let initial = NativeWidgetData.from(shared: bridge.sharedData)
        self.data = initial
        model.data = initial
        model.date = date
        hosting = NSHostingView(rootView: NativeWidgetCanvasView(model: model))
        hosting.autoresizingMask = [.width, .height]
        view = hosting
    }

    /// Called by the coordinator after the controller's view is attached to its window.
    func refreshPermissionOverlays() {
        syncPermissionButtons()
    }

    public func present(
        _ instances: [WidgetInstance],
        sourceWidgetIDs: Set<String> = [],
        canvas explicitCanvas: NativeWidgetSize? = nil,
        overlap: WidgetOverlap = .spread,
        geometries: [String: WidgetGeometry] = [:],
        avoiding avoidance: NativeWidgetExclusion? = nil,
        avoidingZones zones: [CGRect] = [],
        now: Date = Date()
    ) {
        self.instances = instances
        self.sourceWidgetIDs = sourceWidgetIDs
        self.geometries = geometries
        self.avoidance = avoidance
        self.avoidanceZones = zones
        let bounds = view.bounds.size
        let size = explicitCanvas ?? NativeWidgetSize(
            width: bounds.width > 0 ? Double(bounds.width) : 1440,
            height: bounds.height > 0 ? Double(bounds.height) : 900
        )
        canvas = size
        placements = zip(NativeWidgetLayout.placements(for: kinds, canvas: size, overlap: overlap,
                                                        avoiding: avoidance, avoidingZones: zones), instances)
            .map { placement, instance in
                var placement = placement
                placement.instance = instance
                return placement
            }
        date = now
        lastSampleAt = now
        sampleData(now: now)
        lastPublishedState = nil
        refresh(force: true, now: now)
        if !didRefreshPermissions {
            didRefreshPermissions = true
            permissionProbe.refresh()
        }
        refreshPermissionActions()
        guard timer == nil else { return }
        let newTimer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.tick(now: Date())
            }
        }
        newTimer.tolerance = 0.2
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    /// One heartbeat. Telemetry and bridge data are sampled at most every 2 s; clock and photo
    /// changes still publish on the tick they happen because the snapshot comparison sees them.
    func tick(now: Date) {
        let sampleDue = lastSampleAt.map { now.timeIntervalSince($0) >= 1.9 } ?? true
        if sampleDue {
            lastSampleAt = now
            sampleData(now: now)
            updateCriticalAlerts(now: now)
        }
        date = now
        refresh(force: false, now: now)
        refreshPermissionActions()
    }

    /// The line the livecheck greps for: it names the native path and the values it drew.
    public var summary: String {
        "native canvas: \(kinds.map(\.rawValue).joined(separator: ",")) custom=\(geometries.count) "
            + "city=\(data.cityName ?? "nil") "
            + "track=\(data.trackTitle ?? "nil") cpu=\(data.cpuLoad.map { String(format: "%.2f", $0) } ?? "nil") "
            + "gpu=\(data.gpuUtilization.map { String(format: "%.2f", $0) } ?? "nil") "
            + "clock=\(avoidance.map { ["x": $0.x, "y": $0.y, "w": $0.width, "h": $0.height].map { "\($0.key):\(Int($0.value))" }.joined(separator: " ") } ?? "none") "
            + "cards=\(placements.map { "\($0.kind.rawValue)@\(Int($0.x)),\(Int($0.y))+\(Int($0.width))x\(Int($0.height))" }.joined(separator: ","))"
    }

    public func setGeometries(_ geometries: [String: WidgetGeometry]) {
        self.geometries = geometries
        refresh(force: false, now: Date())
        syncPermissionButtons()
    }

    /// Samples only what the cards on this canvas need. Without a System Telemetry card the full
    /// read (process list, disk lookup, SMC fan, RAM/CPU/thermal) is skipped entirely; GPU and
    /// Network Speed each ask only for their own cheap read.
    private func sampleData(now: Date) {
        let kinds = self.kinds
        let needsTelemetry = NativeWidgetKind.requestsTelemetry(kinds)
        let needsNetwork = NativeWidgetKind.requestsNetworkRate(kinds)
        let needsGPU = self.needsGPU
        let needsHostMetrics = kinds.contains(.battery) || kinds.contains(.diskLoad)
        let needsBattery = kinds.contains(.battery)
        let needsPhoto = kinds.contains(.photo)

        let telem: SystemTelemetryReading?
        if needsTelemetry {
            telem = telemetryProvider.read(now: now, includeGPU: needsGPU, includeTelemetry: true)
        } else if needsGPU || needsNetwork {
            telem = telemetryProvider.read(
                now: now, includeGPU: needsGPU, includeTelemetry: false, includeNetwork: needsNetwork
            )
        } else {
            telem = nil
        }

        let shared: SharedData? = bridge.sharedData
        var newData = NativeWidgetData.from(
            shared: shared,
            nextEvent: shared?.calendarEvents.first,
            batteryLevel: needsBattery ? Self.batteryLevel() : nil,
            cpuLoad: needsHostMetrics ? fallbackCPU.utilization() : nil,
            diskFreeGigabytes: needsHostMetrics ? Self.diskFreeGigabytes() : nil,
            telemetry: telem,
            photo: needsPhoto ? PhotoFrameProvider.resolve(at: now) : nil,
            mediaAdapterAvailable: mediaAdapterAvailable
        )
        if needsTelemetry {
            ramHistory.record(telem?.ramUsedFraction, at: now)
            newData.ramHistory = ramHistory.values
        }
        data = newData
    }

    private func resolvedPhotos(at date: Date) -> [String: String] {
        var result: [String: String] = [:]
        for placement in placements where placement.kind == .photo {
            let source = placement.instance?.photoSource ?? PhotoFrameProvider.configuredSource()
            let interval = placement.instance?.refreshInterval ?? PhotoFrameProvider.slideshowInterval
            if let photo = PhotoFrameProvider.resolve(
                source: source, at: date, interval: min(120, max(1, interval))
            ) {
                result[placement.id] = photo.path
            }
        }
        return result
    }

    private static func minuteIndex(_ date: Date) -> Int {
        Int(floor(date.timeIntervalSince1970 / 60))
    }

    private func refresh(force: Bool, now: Date) {
        // The hosting view is built once; only a snapshot that differs from the last publish
        // touches observable state, so an unchanged tick no longer re-lays every card.
        let visiblePlacements = placements.filter { $0.instance?.isFloatingAboveWindows != true }
        let state = PublishedState(
            placements: placements,
            data: data,
            geometries: geometries,
            minute: Self.minuteIndex(now),
            photos: resolvedPhotos(at: now)
        )
        let changed = force || state != lastPublishedState
        if changed {
            lastPublishedState = state
            publishCount += 1
            model.placements = visiblePlacements
            model.data = data
            model.date = now
            model.geometries = geometries
        }
        updateFloatingWindow(rebuild: changed, now: now)
    }

    /// Adds an Allow button to a card when its data source needs a permission the user has not
    /// granted yet. The list is tiny (Calendars, Location), so it is recomputed on the 1 s tick
    /// and only published when the title set changes.
    private func refreshPermissionActions() {
        var specs: [String: String] = [:]
        var titles: [String: String] = [:]
        for placement in placements {
            guard let specID = permissionSpecID(for: placement),
                  let spec = PermissionCatalog.spec(id: specID) else { continue }
            let status = permissionProbe.status(for: spec)
            guard status == .notDetermined || status == .denied else { continue }
            specs[placement.id] = specID
            titles[placement.id] = WijetiL10n.localized(
                .permissionsAllowNamed, ["permission": spec.title]
            )
        }
        permissionSpecsByPlacement = specs
        if permissionTitles != titles {
            permissionTitles = titles
        }
        syncPermissionButtons()
        handlePermissionTransitions()
    }

    /// Keep one small click-through-safe panel per Allow button. The canvas window stays
    /// `ignoresMouseEvents`, so only the button area takes clicks.
    private func syncPermissionButtons() {
        guard let canvasWindow = view.window else {
            closePermissionPanels()
            return
        }
        for id in Array(permissionPanels.keys) where permissionTitles[id] == nil {
            closePermissionPanel(for: id)
        }
        let visiblePlacements = placements.filter { $0.instance?.isFloatingAboveWindows != true }
        for (id, title) in permissionTitles {
            guard let placement = visiblePlacements.first(where: { $0.id == id }) else {
                closePermissionPanel(for: id)
                continue
            }
            let cardFrame = frames[id] ?? CGRect(
                x: placement.x, y: placement.y,
                width: placement.width, height: placement.height
            )
            let panel: NSPanel
            if let existing = permissionPanels[id] {
                panel = existing
            } else {
                let created = PermissionOverlayPanel.make()
                permissionPanels[id] = created
                panel = created
            }
            let button: NSButton
            if let existing = panel.contentView as? NSButton {
                button = existing
                button.title = title
            } else {
                let created = NSButton(title: title, target: nil, action: nil)
                created.bezelStyle = .rounded
                created.controlSize = .small
                created.font = .systemFont(ofSize: 10, weight: .semibold)
                created.setContentHuggingPriority(.required, for: .horizontal)
                created.autoresizingMask = [.width, .height]
                panel.contentView = created
                button = created
            }
            let target = PermissionButtonTarget { [weak self] in
                self?.requestPermission(forPlacement: id)
            }
            permissionTargets[id] = target
            button.target = target
            button.action = #selector(PermissionButtonTarget.fire)
            let size = button.fittingSize
            guard size.width > 1, size.height > 1 else { continue }
            let scale = CGFloat(geometries[id]?.contentScale ?? 1)
            let frame = PermissionButtonPlacement.panelFrame(
                cardFrame: cardFrame,
                scale: scale,
                buttonSize: size,
                canvasHeight: view.bounds.height,
                windowFrame: canvasWindow.frame
            )
            panel.level = canvasWindow.level
            panel.alphaValue = canvasWindow.alphaValue
            if panel.frame != frame {
                panel.setFrame(frame, display: true)
            }
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
            panel.order(.above, relativeTo: canvasWindow.windowNumber)
        }
    }

    private func closePermissionPanel(for id: String) {
        permissionPanels.removeValue(forKey: id)?.close()
        permissionTargets.removeValue(forKey: id)
    }

    private func closePermissionPanels() {
        for panel in permissionPanels.values { panel.close() }
        permissionPanels.removeAll()
        permissionTargets.removeAll()
    }

    private func permissionSpecID(for placement: NativeWidgetPlacement) -> String? {
        switch placement.kind {
        case .calendar:
            return "calendars"
        case .weather:
            let city = placement.instance?.city?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard city.isEmpty else { return nil }
            guard data.temperatureCelsius == nil || data.condition == nil else { return nil }
            return "location"
        default:
            return nil
        }
    }

    private func requestPermission(forPlacement placementID: String) {
        guard let specID = permissionSpecsByPlacement[placementID],
              let spec = PermissionCatalog.spec(id: specID) else { return }
        requestedPermissionIDs.insert(specID)
        permissionProbe.request(spec)
    }

    private func handlePermissionTransitions() {
        guard !requestedPermissionIDs.isEmpty else { return }
        for id in requestedPermissionIDs {
            guard let spec = PermissionCatalog.spec(id: id),
                  permissionProbe.status(for: spec) == .granted else { continue }
            requestedPermissionIDs.remove(id)
            switch id {
            case "calendars":
                NativeFeeds.shared.refreshCalendar()
            case "location":
                fillOpenMeteoIfNeeded()
            default:
                break
            }
        }
    }

    private func fillOpenMeteoIfNeeded() {
        guard !dataSources.hasOpenMeteoLocation, !locationFillInFlight else { return }
        locationFillInFlight = true
        Task { @MainActor in
            _ = await dataSources.useCurrentLocation()
            locationFillInFlight = false
        }
    }

    func updateFloatingWindow(rebuild: Bool = true, now: Date = Date()) {
        let floating = placements.filter { $0.instance?.isFloatingAboveWindows == true }
        guard !floating.isEmpty, let frame = onFloatingFrame?() else {
            floatingWindow?.close()
            floatingWindow = nil
            return
        }
        if let window = floatingWindow, let view = window.contentView as? NSHostingView<NativeWidgetCanvasView> {
            if window.frame != frame { window.setFrame(frame, display: true) }
            if rebuild {
                view.rootView = NativeWidgetCanvasView(
                    placements: floating, data: data, date: now, geometries: geometries
                )
            }
        } else {
            let root = NativeWidgetCanvasView(
                placements: floating, data: data, date: now, geometries: geometries
            )
            let window = DesktopWindow(frame: frame)
            window.apply(type: .floating)
            window.alphaValue = floatingAlpha
            window.contentView = NSHostingView(rootView: root)
            window.orderFrontRegardless()
            floatingWindow = window
        }
    }

    /// Opt-in alerts only: a widget with `criticalAlertMinutes` set (default nil) gets one log line
    /// and one local notification when RAM or disk stays in the critical band for that long.
    private func updateCriticalAlerts(now: Date) {
        let enabled = instances.filter {
            $0.kind == .systemTelemetry && ($0.criticalAlertMinutes ?? 0) > 0
        }
        let enabledIDs = Set(enabled.map(\.id))
        alertTrackers = alertTrackers.filter { enabledIDs.contains($0.key) }
        guard !enabled.isEmpty else { return }

        let ramLevel = TelemetryThresholds.ramLevel(data.ramUsedFraction)
        let freeFraction: Double? = {
            guard let free = data.diskFreeGigabytes, let total = data.diskTotalGigabytes, total > 0 else {
                return nil
            }
            return min(max(free / total, 0), 1)
        }()
        let diskLevel = TelemetryThresholds.diskLevel(freeFraction: freeFraction)

        for instance in enabled {
            guard let minutes = instance.criticalAlertMinutes, minutes > 0 else { continue }
            let hold = minutes * 60
            var tracker = alertTrackers[instance.id] ?? TelemetryCriticalAlertTracker(holdDuration: hold)
            if tracker.holdDuration != hold {
                tracker = TelemetryCriticalAlertTracker(holdDuration: hold)
            }
            let fired = tracker.update(ramLevel: ramLevel, diskLevel: diskLevel, at: now)
            alertTrackers[instance.id] = tracker
            for metric in fired {
                let detail: String
                if metric == .ram {
                    detail = "RAM usage \(TelemetryFormat.percent(data.ramUsedFraction))"
                } else {
                    detail = "Storage \(TelemetryFormat.percent(freeFraction)) free"
                }
                TelemetryAlertNotifier.post(
                    identifier: "wijeti.telemetry.\(instance.id).\(metric.rawValue)",
                    title: "\(metric.title) is critical",
                    body: "\(detail) for \(Int(minutes.rounded())) min."
                )
            }
        }
    }

    /// Card content is drawn from the bridge block KatiKati publishes; host metrics are measured
    /// locally. A missing bridge file leaves the cards in their documented empty state.
    ///
    /// Defaults preserve the old one-shot preview behaviour; the live canvas passes each gate
    /// explicitly so an idle desktop never pays for a sampler it does not display.
    public static func liveData(
        from bridge: BridgeHost,
        includeGPU: Bool = false,
        includeTelemetry: Bool = true,
        includeNetwork: Bool = false,
        includeHostMetrics: Bool = true,
        includePhoto: Bool = true,
        mediaAdapterAvailable: Bool = true
    ) -> NativeWidgetData {
        let shared: SharedData? = bridge.sharedData
        let reading: SystemTelemetryReading?
        if includeTelemetry {
            reading = telemetry.read(includeGPU: includeGPU, includeTelemetry: true)
        } else if includeGPU || includeNetwork {
            reading = telemetry.read(
                includeGPU: includeGPU, includeTelemetry: false, includeNetwork: includeNetwork
            )
        } else {
            reading = nil
        }
        return NativeWidgetData.from(
            shared: shared,
            nextEvent: shared?.calendarEvents.first,
            batteryLevel: includeHostMetrics ? batteryLevel() : nil,
            cpuLoad: includeHostMetrics ? cpuLoad() : nil,
            diskFreeGigabytes: includeHostMetrics ? diskFreeGigabytes() : nil,
            telemetry: reading,
            photo: includePhoto ? PhotoFrameProvider.resolve() : nil,
            mediaAdapterAvailable: mediaAdapterAvailable
        )
    }

    /// One reader per process for static previews: the network rate is a delta between two calls,
    /// so a fresh provider on every call would never have a previous sample to subtract. The live
    /// canvas owns its own provider instance (see `telemetryProvider`).
    private static let telemetry = SystemTelemetryProvider()
    private static let liveCPU = CPUSampler()

    /// Renders the canvas as it stands, for `--snapshot-dir` and the render test.
    ///
    /// It is the same hosting view the desktop window shows, so the pixels are the cards the user
    /// sees — not a re-render through a different path.
    public func snapshotImage() -> NSImage? {
        let bounds = view.bounds
        guard bounds.width > 1, bounds.height > 1,
              let rep = view.bitmapImageRepForCachingDisplay(in: bounds)
        else { return nil }
        view.cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }

    public func stop() {
        closePermissionPanels()
        floatingWindow?.close()
        floatingWindow = nil
        timer?.invalidate()
        timer = nil
    }

    private static func batteryLevel() -> Double? {
        BatteryReader.levelFraction()
    }

    /// Real processor time (tick deltas), not the 1-minute run-queue load average.
    private static func cpuLoad() -> Double? {
        liveCPU.utilization()
    }

    private static func diskFreeGigabytes() -> Double? {
        SystemTelemetryProvider.diskCapacity().free
    }
}

/// Retains the closure behind an NSButton target, like the warning toast does.
final class PermissionButtonTarget: NSObject {
    let handler: @MainActor () -> Void

    init(handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }

    @objc func fire() {
        MainActor.assumeIsolated { handler() }
    }
}

/// A tiny non-activating panel for one Allow button. Its window accepts mouse events, while the
/// full-screen canvas behind it stays click-through.
@MainActor
enum PermissionOverlayPanel {
    static func make() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.level = .normal
        return panel
    }
}

/// Converts a canvas-local top-left card rectangle into a Cocoa screen rectangle for the
/// button panel, anchored to the card's bottom-right corner.
enum PermissionButtonPlacement {
    static func panelFrame(
        cardFrame: CGRect,
        scale: CGFloat,
        buttonSize: CGSize,
        canvasHeight: CGFloat,
        windowFrame: CGRect,
        inset: CGFloat = 6
    ) -> CGRect {
        let width = cardFrame.width * scale
        let height = cardFrame.height * scale
        let localX = cardFrame.minX + width - buttonSize.width - inset
        let localY = cardFrame.minY + height - buttonSize.height - inset
        return CGRect(
            x: windowFrame.minX + localX,
            y: windowFrame.minY + canvasHeight - localY - buttonSize.height,
            width: buttonSize.width,
            height: buttonSize.height
        )
    }
}

/// One card, for the library preview: no timer and no window, just the renderer.
public struct NativeWidgetPreviewView: View {
    let kind: NativeWidgetKind
    let data: NativeWidgetData
    let date: Date

    public init(kind: NativeWidgetKind, data: NativeWidgetData, date: Date = Date()) {
        self.kind = kind
        self.data = data
        self.date = date
    }

    public var body: some View {
        NativeWidgetCardView(
            kind: kind,
            content: NativeWidgetModel.content(for: kind, data: data, at: date),
            style: .style(for: kind),
            ramHistory: data.ramHistory
        )
        .frame(width: NativeWidgetLayout.size(for: kind).width,
               height: NativeWidgetLayout.size(for: kind).height)
    }
}
