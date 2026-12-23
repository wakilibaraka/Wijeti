import AppKit
import IOKit.ps
import SwiftUI
import WijetiCore

/// Snapshot of everything the HUD can show. Rebuilt on a timer and on bridge changes; the
/// SwiftUI layer never reads files or the bridge itself.
public struct OverlayHUDData: Equatable {
    public var city: String?
    public var temperatureCelsius: Double?
    public var condition: String?
    public var trackTitle: String?
    public var artist: String?
    public var isPlaying: Bool
    public var batteryLevel: Double?
    public var locationCaption: String?
    /// Live throughput, bytes per second, read only while a Network module is enabled.
    public var networkDownBytesPerSecond: Double?
    public var networkUpBytesPerSecond: Double?
    /// GPU utilization, 0…1, read only while a GPU module is enabled.
    public var gpuUtilization: Double?
    /// CPU, RAM and thermal pressure, sampled together only while one of those modules is enabled.
    public var cpuLoad: Double?
    public var ramUsedFraction: Double?
    public var thermalPressure: ThermalPressure
    /// The five-state media answer, so the HUD can say "no player" instead of "nothing playing".
    public var nowPlayingState: NowPlayingState

    public init(city: String? = nil, temperatureCelsius: Double? = nil, condition: String? = nil,
                trackTitle: String? = nil, artist: String? = nil, isPlaying: Bool = false,
                batteryLevel: Double? = nil, locationCaption: String? = nil,
                networkDownBytesPerSecond: Double? = nil, networkUpBytesPerSecond: Double? = nil,
                gpuUtilization: Double? = nil, cpuLoad: Double? = nil,
                ramUsedFraction: Double? = nil, thermalPressure: ThermalPressure = .unknown,
                nowPlayingState: NowPlayingState = .idle) {
        self.city = city
        self.temperatureCelsius = temperatureCelsius
        self.condition = condition
        self.trackTitle = trackTitle
        self.artist = artist
        self.isPlaying = isPlaying
        self.batteryLevel = batteryLevel
        self.locationCaption = locationCaption
        self.networkDownBytesPerSecond = networkDownBytesPerSecond
        self.networkUpBytesPerSecond = networkUpBytesPerSecond
        self.gpuUtilization = gpuUtilization
        self.cpuLoad = cpuLoad
        self.ramUsedFraction = ramUsedFraction
        self.thermalPressure = thermalPressure
        self.nowPlayingState = nowPlayingState
    }
}

/// Draws the 7-zone HUD on a transparent desktop window per display: above the video wallpaper,
/// below the desktop icons, never interactive.
/// Not `@MainActor`: `HostApp.start/stop` are non-isolated, and every caller here runs on the
/// main thread anyway (windows, timers and SwiftUI all do).
final class OverlayController: ObservableObject {
    @Published private(set) var layout: OverlayLayout
    @Published private(set) var data = OverlayHUDData()

    static let didChangeNotification = Notification.Name("com.wijeti.overlayDidChange")

    private let store: OverlayLayoutStore
    private let bridge = BridgeHost()
    private var windows: [String: NSWindow] = [:]
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    /// Last GPU reading written to the log, so the HUD's GPU module reports what it sampled
    /// without repeating the same line every 20 seconds.
    private var lastLoggedGPU: Double?
    private var hasLoggedGPU = false
    /// Its own counter sampler, so the HUD's interval is not consumed by the canvas' reader.
    private let networkSampler = NetworkRateSampler()
    /// One sampler serves the CPU, RAM and thermal modules together.
    private let systemMetrics = SystemMetricsSampler()

    var onStateChange: (() -> Void)?

    init(store: OverlayLayoutStore) {
        self.store = store
        layout = store.load()
    }

    var isEnabled: Bool { layout.isEnabled }

    func start() {
        installObservers()
        if layout.isEnabled { rebuild() }
        updateTimer()
        refreshData()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        windows.values.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }

    func setEnabled(_ enabled: Bool) {
        guard layout.isEnabled != enabled else { return }
        layout.isEnabled = enabled
        persist()
        if enabled {
            rebuild()
            refreshData()
        } else {
            windows.values.forEach { $0.orderOut(nil) }
        }
        updateTimer()
        notify()
    }

    private func updateTimer() {
        if layout.isEnabled {
            guard timer == nil else { return }
            let newTimer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refreshData() }
            }
            newTimer.tolerance = 5
            RunLoop.main.add(newTimer, forMode: .common)
            timer = newTimer
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    func update(_ mutate: (inout OverlayLayout) -> Void) {
        mutate(&layout)
        persist()
        rebuild()
        notify()
    }

    /// The active scene's title/POI line, shown by the Location module.
    func setLocationCaption(_ caption: String?) {
        guard data.locationCaption != caption else { return }
        data.locationCaption = caption
    }

    func refreshData() {
        let shared: SharedData? = bridge.sharedData
        let weather = shared?.weather
        let nowPlaying = shared?.nowPlaying
        let state = NowPlayingState.resolve(
            snapshot: nowPlaying,
            adapterAvailable: NowPlayingProbe.adapterAvailable(bundle: .main)
        )
        // The driver is touched only when the user has put a GPU module on the HUD: an idle
        // desktop with no GPU consumer does no IOKit work at all.
        // Throughput is the same rule: nothing is read unless the user put the module on the HUD.
        let wantsNetwork = layout.modules.contains { $0.isEnabled && $0.kind == .network }
        let rates: (down: Double?, up: Double?) = wantsNetwork ? networkSampler.rates() : (nil, nil)
        let wantsGPU = layout.modules.contains { $0.isEnabled && $0.kind == .gpu }
        let gpu = wantsGPU ? SystemTelemetryProvider.gpuUtilization() : nil
        if wantsGPU, !hasLoggedGPU || gpu != lastLoggedGPU {
            hasLoggedGPU = true
            lastLoggedGPU = gpu
            NSLog("hud: gpu module reads %@", gpu.map(TelemetryFormat.percent) ?? "—")
        }
        let wantsMetrics = layout.modules.contains { module in
            module.isEnabled && (module.kind == .cpu || module.kind == .ram || module.kind == .thermal)
        }
        let metrics = wantsMetrics ? systemMetrics.sample() : nil
        data = OverlayHUDData(
            city: weather?.place,
            temperatureCelsius: weather?.temperatureCelsius,
            condition: weather?.condition,
            trackTitle: state.snapshot?.title,
            artist: state.snapshot?.artist,
            isPlaying: state.isPlaying,
            batteryLevel: Self.batteryLevel(),
            locationCaption: data.locationCaption,
            networkDownBytesPerSecond: rates.down,
            networkUpBytesPerSecond: rates.up,
            gpuUtilization: gpu,
            cpuLoad: metrics?.cpuLoad,
            ramUsedFraction: metrics?.ramUsedFraction,
            thermalPressure: metrics?.thermalPressure ?? .unknown,
            nowPlayingState: state
        )
    }

    private func rebuild() {
        let screens = NSScreen.screens
        let keys = Set(screens.map(Self.key(for:)))
        for (key, window) in windows where !keys.contains(key) {
            window.orderOut(nil)
            windows.removeValue(forKey: key)
        }
        guard layout.isEnabled else {
            windows.values.forEach { $0.orderOut(nil) }
            return
        }
        for screen in screens {
            let key = Self.key(for: screen)
            let window = windows[key] ?? makeWindow(for: screen)
            window.setFrame(screen.frame, display: true)
            if let hosting = window.contentView as? NSHostingView<OverlayHUDView> {
                hosting.rootView = OverlayHUDView(controller: self)
            }
            windows[key] = window
            window.orderFrontRegardless()
        }
    }

    private func makeWindow(for screen: NSScreen) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false, screen: screen)
        // Above the video wallpaper window, below the desktop icons and every app window.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isMovable = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        let hosting = NSHostingView(rootView: OverlayHUDView(controller: self))
        hosting.frame = CGRect(origin: .zero, size: screen.frame.size)
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting
        return window
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let reevaluate: (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.rebuild()
                self.refreshData()
            }
        }
        observers = [
            center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                               object: nil, queue: .main, using: reevaluate),
            center.addObserver(forName: VideoWallpaperController.didChangeNotification,
                               object: nil, queue: .main) { [weak self] note in
                let controller = note.object as? VideoWallpaperController
                Task { @MainActor in
                    guard let self else { return }
                    if let controller {
                        self.setLocationCaption(controller.currentTitle)
                    }
                    self.refreshData()
                }
            },
        ]
    }

    private func persist() {
        try? store.save(layout)
    }

    private func notify() {
        onStateChange?()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    private static func key(for screen: NSScreen) -> String {
        if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return number.stringValue
        }
        return screen.localizedName
    }

    static func batteryLevel() -> Double? {
        BatteryReader.levelFraction()
    }
}

// MARK: - HUD

/// The HUD canvas: one module per zone, anchored with the same margins the editor previews.
struct OverlayHUDView: View {
    @ObservedObject var controller: OverlayController

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.clear
                ForEach(controller.layout.activeModules) { module in
                    OverlayModuleView(module: module, data: controller.data)
                        .padding(module.style.clampedMargin)
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: Self.alignment(for: module.zone))
                        .shadow(color: .black.opacity(module.style.clampedShadow),
                                radius: module.style.clampedFontSize / 7, x: 0, y: 1)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func alignment(for zone: OverlayZone) -> Alignment {
        switch zone {
        case .topLeft: return .topLeading
        case .topCenter: return .top
        case .topRight: return .topTrailing
        case .center: return .center
        case .bottomLeft: return .bottomLeading
        case .bottomCenter: return .bottom
        case .bottomRight: return .bottomTrailing
        }
    }
}

/// One HUD line: clock, date, the scene's caption, weather, now playing, battery or free text.
struct OverlayModuleView: View {
    let module: OverlayModule
    let data: OverlayHUDData

    var body: some View {
        Group {
            switch module.kind {
            case .clock:
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(Self.time(context.date))
                }
            case .date:
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(Self.date(context.date))
                }
            case .location:
                if let caption = data.locationCaption {
                    Text(caption)
                } else {
                    Text("Set a scene to show its location")
                }
            case .weather:
                Text(Self.weather(data))
            case .nowPlaying:
                Text(Self.nowPlaying(data))
            case .battery:
                Text(Self.battery(data))
            case .customText:
                Text(module.text)
            case .gpu:
                Text(Self.gpu(data))
            case .network:
                Text(Self.network(data))
            case .cpu:
                Text(Self.cpu(data))
            case .ram:
                Text(Self.ram(data))
            case .thermal:
                Text(Self.thermal(data))
            }
        }
        .font(.system(size: module.style.clampedFontSize, weight: Self.weight(module.style.weight),
                      design: .rounded))
        .foregroundStyle(Self.color(module.style.colorHex))
        .lineLimit(2)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, d MMMM"
        return formatter
    }()

    static func time(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }

    static func date(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }

    static func weather(_ data: OverlayHUDData) -> String {
        guard let temperature = data.temperatureCelsius else { return "—" }
        let value = "\(Int(temperature.rounded()))°"
        if let condition = data.condition, !condition.isEmpty { return "\(value) · \(condition)" }
        if let city = data.city, !city.isEmpty { return "\(value) · \(city)" }
        return value
    }

    static func nowPlaying(_ data: OverlayHUDData) -> String {
        guard let title = data.nowPlayingState.snapshot?.title else {
            return data.nowPlayingState.emptyTitle ?? "Nothing playing"
        }
        let prefix = data.nowPlayingState.isPlaying ? "▶︎ " : "❚❚ "
        if let artist = data.nowPlayingState.snapshot?.artist, !artist.isEmpty {
            return "\(prefix)\(title) — \(artist)"
        }
        return prefix + title
    }

    static func gpu(_ data: OverlayHUDData) -> String {
        guard let utilization = data.gpuUtilization, utilization.isFinite else {
            return TelemetryPlaceholder.missing
        }
        return "GPU \(TelemetryFormat.percent(utilization))"
    }

    static func network(_ data: OverlayHUDData) -> String {
        guard data.networkDownBytesPerSecond != nil || data.networkUpBytesPerSecond != nil else {
            return TelemetryPlaceholder.missing
        }
        return TelemetryFormat.network(
            down: data.networkDownBytesPerSecond,
            up: data.networkUpBytesPerSecond
        )
    }

    static func cpu(_ data: OverlayHUDData) -> String {
        guard let load = data.cpuLoad, load.isFinite else { return TelemetryPlaceholder.missing }
        return "CPU \(TelemetryFormat.percent(load))"
    }

    static func ram(_ data: OverlayHUDData) -> String {
        guard let used = data.ramUsedFraction, used.isFinite else { return TelemetryPlaceholder.missing }
        return "RAM \(TelemetryFormat.percent(used))"
    }

    static func thermal(_ data: OverlayHUDData) -> String {
        guard data.thermalPressure != .unknown else { return TelemetryPlaceholder.missing }
        return "Thermal \(data.thermalPressure.title)"
    }

    static func battery(_ data: OverlayHUDData) -> String {
        guard let level = data.batteryLevel else { return "—" }
        return "\(Int((level * 100).rounded()))%"
    }

    static func weight(_ weight: OverlayFontWeight) -> Font.Weight {
        switch weight {
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }

    static func color(_ hex: String) -> Color {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let number = UInt32(value, radix: 16) else { return .white }
        return Color(red: Double((number >> 16) & 0xFF) / 255,
                     green: Double((number >> 8) & 0xFF) / 255,
                     blue: Double(number & 0xFF) / 255)
    }
}
