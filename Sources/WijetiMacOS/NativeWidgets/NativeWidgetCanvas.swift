import AppKit
import IOKit.ps
import SwiftUI
import WijetiCore

/// The native widget runtime: SwiftUI cards for every kind `PresetCatalog` ships, positioned by
/// `NativeWidgetLayout` and fed by the same bridge block the wallpaper and lock surfaces read.

public struct NativeWidgetCardView: View {
    let kind: NativeWidgetKind
    let content: NativeWidgetContent
    let style: NativeWidgetStyle

    public init(kind: NativeWidgetKind, content: NativeWidgetContent, style: NativeWidgetStyle) {
        self.kind = kind
        self.content = content
        self.style = style
    }

    private var accent: Color { Color(wijetiHex: style.accentHex) }
    private var primary: Color { style.isDark ? .white.opacity(0.94) : .black.opacity(0.86) }
    private var secondary: Color { style.isDark ? .white.opacity(0.62) : .black.opacity(0.55) }

    public var body: some View {
        cardContent
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(surface)
            .clipShape(RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                    .strokeBorder(accent.opacity(0.22), lineWidth: 1)
            )
    }

    @ViewBuilder
    private var surface: some View {
        if style.usesBlur {
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                Color(wijetiHex: style.surfaceHex).opacity(0.55)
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
                Text(city).font(.system(size: 12, weight: .semibold)).foregroundStyle(secondary)
                Text(temperature).font(.system(size: 40, weight: .light, design: .rounded)).foregroundStyle(primary)
                Text(condition).font(.system(size: 12)).foregroundStyle(accent)
                Text(range).font(.system(size: 10)).foregroundStyle(secondary)
            }
        case let .nowPlaying(title, artist, isPlaying):
            HStack(spacing: 12) {
                Circle().fill(accent.opacity(0.85)).frame(width: 34, height: 34)
                    .overlay(Image(systemName: isPlaying ? "play.fill" : "pause.fill")
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(.black.opacity(0.7)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(primary).lineLimit(1)
                    Text(artist).font(.system(size: 11)).foregroundStyle(secondary).lineLimit(1)
                }
            }
        case let .clock(time, date):
            VStack(alignment: .leading, spacing: 2) {
                Text(time).font(.system(size: 38, weight: .semibold, design: .rounded)).foregroundStyle(primary)
                Text(date).font(.system(size: 11, weight: .medium)).foregroundStyle(accent)
            }
        case let .calendar(day, weekday, nextEvent, nextTime):
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 0) {
                    Text(String(weekday.prefix(3)).uppercased())
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(accent)
                    Text(day).font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(primary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(nextEvent).font(.system(size: 11, weight: .semibold)).foregroundStyle(primary).lineLimit(2)
                    if !nextTime.isEmpty {
                        Text(nextTime).font(.system(size: 10)).foregroundStyle(secondary)
                    }
                }
            }
        case let .battery(percent, cpu, level):
            VStack(alignment: .leading, spacing: 6) {
                Text(percent).font(.system(size: 24, weight: .semibold, design: .rounded)).foregroundStyle(primary)
                ProgressView(value: level).tint(accent).frame(width: 120)
                Text("CPU \(cpu)").font(.system(size: 10)).foregroundStyle(secondary)
            }
        case let .disk(free, load):
            VStack(alignment: .leading, spacing: 4) {
                Text(free).font(.system(size: 15, weight: .semibold)).foregroundStyle(primary)
                Text(load).font(.system(size: 10)).foregroundStyle(secondary)
            }
        case let .dayProgress(percent, fraction, caption):
            VStack(alignment: .leading, spacing: 6) {
                Text(percent).font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(primary)
                ProgressView(value: fraction).tint(accent).frame(width: 150)
                Text(caption).font(.system(size: 10)).foregroundStyle(secondary)
            }
        case let .lyrics(line, artist):
            VStack(alignment: .leading, spacing: 4) {
                Text(line).font(.system(size: 13, weight: .medium)).italic().foregroundStyle(primary).lineLimit(2)
                Text(artist).font(.system(size: 10)).foregroundStyle(secondary)
            }
        case let .crypto(price, caption):
            VStack(alignment: .leading, spacing: 2) {
                Text(price).font(.system(size: 22, weight: .semibold, design: .monospaced)).foregroundStyle(accent)
                Text(caption).font(.system(size: 10)).foregroundStyle(secondary)
            }
        case let .quote(text, caption):
            VStack(alignment: .leading, spacing: 6) {
                Text("“\(text)”").font(.system(size: 12, weight: .medium, design: .serif))
                    .foregroundStyle(primary).lineLimit(4)
                Text(caption).font(.system(size: 9)).foregroundStyle(secondary)
            }
        case let .magic8Ball(answer):
            VStack(spacing: 6) {
                Circle().fill(Color.black).frame(width: 70, height: 70)
                    .overlay(Circle().fill(accent.opacity(0.35)).frame(width: 26, height: 26))
                Text(answer).font(.system(size: 10, weight: .medium)).foregroundStyle(primary)
                    .multilineTextAlignment(.center).lineLimit(3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The whole canvas for one screen and layer: cards at their layout offsets, one shared tick.
public struct NativeWidgetCanvasView: View {
    let placements: [NativeWidgetPlacement]
    let data: NativeWidgetData
    let date: Date
    /// Geometry authored in Edit Desktop Layout, keyed by `NativeWidgetKind.rawValue`.
    /// Absent entries keep the deterministic `NativeWidgetLayout` position.
    let geometries: [String: WidgetGeometry]

    public init(placements: [NativeWidgetPlacement], data: NativeWidgetData, date: Date,
                geometries: [String: WidgetGeometry] = [:]) {
        self.placements = placements
        self.data = data
        self.date = date
        self.geometries = geometries
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(placements.enumerated()), id: \.offset) { _, placement in
                let geometry = geometries[placement.kind.rawValue]
                let width = geometry?.width ?? placement.width
                let height = geometry?.height ?? placement.height
                let x = geometry?.x ?? placement.x
                let y = geometry?.y ?? placement.y
                NativeWidgetCardView(
                    kind: placement.kind,
                    content: NativeWidgetModel.content(for: placement.kind, data: data, at: date),
                    style: .style(for: placement.kind)
                )
                .frame(width: width, height: height)
                .scaleEffect(geometry?.contentScale ?? 1, anchor: .topLeading)
                .offset(x: x, y: y)
                .zIndex(Double((geometry?.windowLevel ?? .desktop).stackingPriority * 1000 + (geometry?.zIndex ?? 0)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Owns one canvas surface: an `NSHostingView` plus the bridge read and the 1 s redraw.
@MainActor
public final class NativeWidgetCanvasController {
    public let view: NSView
    private let bridge: BridgeHost
    private var timer: Timer?
    /// Where the cards ended up, in canvas points from the work area's top-left. The coordinator
    /// publishes these to the bridge; the layout tests pin the same values.
    public private(set) var placements: [NativeWidgetPlacement] = []
    /// The size `placements` were computed for, so a resized window can be told apart from a
    /// policy change without recomputing the layout.
    public private(set) var canvas: NativeWidgetSize = NativeWidgetSize(width: 1440, height: 900)
    private let hosting: NSHostingView<NativeWidgetCanvasView>
    private var data: NativeWidgetData
    private var date: Date
    private(set) public var kinds: [NativeWidgetKind] = []
    /// Persisted frames for the kinds on this canvas, applied over the layout defaults.
    public private(set) var geometries: [String: WidgetGeometry] = [:]

    /// Frames actually on screen, for the layout editor's hit testing.
    public var frames: [String: CGRect] {
        var result: [String: CGRect] = [:]
        for placement in placements {
            if let geometry = geometries[placement.kind.rawValue] {
                result[placement.kind.rawValue] = geometry.frame
            } else {
                result[placement.kind.rawValue] = CGRect(
                    x: placement.x, y: placement.y,
                    width: placement.width, height: placement.height
                )
            }
        }
        return result
    }

    public init(bridge: BridgeHost = BridgeHost(), date: Date = Date()) {
        self.bridge = bridge
        self.date = date
        let initial = NativeWidgetData.from(shared: bridge.katiKatiState?.sharedData)
        self.data = initial
        hosting = NSHostingView(rootView: NativeWidgetCanvasView(placements: [], data: initial, date: date))
        hosting.autoresizingMask = [.width, .height]
        view = hosting
    }

    public func present(
        _ kinds: [NativeWidgetKind],
        canvas explicitCanvas: NativeWidgetSize? = nil,
        overlap: WidgetOverlap = .spread,
        geometries: [String: WidgetGeometry] = [:]
    ) {
        self.kinds = kinds
        self.geometries = geometries
        let bounds = view.bounds.size
        let size = explicitCanvas ?? NativeWidgetSize(
            width: bounds.width > 0 ? Double(bounds.width) : 1440,
            height: bounds.height > 0 ? Double(bounds.height) : 900
        )
        canvas = size
        placements = NativeWidgetLayout.placements(for: kinds, canvas: size, overlap: overlap)
        date = Date()
        data = Self.liveData(from: bridge)
        refresh()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.date = Date()
                self.data = Self.liveData(from: self.bridge)
                self.refresh()
            }
        }
    }

    /// The line the livecheck greps for: it names the native path and the values it drew.
    public var summary: String {
        "native canvas: \(kinds.map(\.rawValue).joined(separator: ",")) custom=\(geometries.count) "
            + "city=\(data.cityName ?? "nil") "
            + "track=\(data.trackTitle ?? "nil") cpu=\(data.cpuLoad.map { String(format: "%.2f", $0) } ?? "nil")"
    }

    public func setGeometries(_ geometries: [String: WidgetGeometry]) {
        self.geometries = geometries
        refresh()
    }

    private func refresh() {
        hosting.rootView = NativeWidgetCanvasView(
            placements: placements, data: data, date: date, geometries: geometries
        )
    }

    /// Card content is drawn from the bridge block KatiKati publishes; host metrics are measured
    /// locally. A missing bridge file leaves the cards in their documented empty state.
    public static func liveData(from bridge: BridgeHost) -> NativeWidgetData {
        let shared = bridge.katiKatiState?.sharedData
        return NativeWidgetData.from(
            shared: shared,
            nextEvent: shared?.calendarEvents.first,
            batteryLevel: batteryLevel(),
            cpuLoad: cpuLoad(),
            diskFreeGigabytes: diskFreeGigabytes()
        )
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    private static func batteryLevel() -> Double? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue(),
                  let dict = description as? [String: Any],
                  let current = dict[kIOPSCurrentCapacityKey] as? Int,
                  let max = dict[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            return Double(current) / Double(max)
        }
        return nil
    }

    private static func cpuLoad() -> Double? {
        var load = [Double](repeating: 0, count: 1)
        guard getloadavg(&load, 1) == 1 else { return nil }
        return min(1, load[0] / Double(ProcessInfo.processInfo.activeProcessorCount))
    }

    private static func diskFreeGigabytes() -> Double? {
        guard let attributes = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
              let free = attributes[.systemFreeSize] as? NSNumber
        else { return nil }
        return free.doubleValue / 1_073_741_824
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
            style: .style(for: kind)
        )
        .frame(width: NativeWidgetLayout.size(for: kind).width,
               height: NativeWidgetLayout.size(for: kind).height)
    }
}

private extension Color {
    init(wijetiHex hex: String) {
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: 1
        )
    }
}
