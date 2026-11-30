import AppKit
import SwiftUI
import WijetiCore

/// A card the lock surface can draw. The user picks these in Settings › Wallpaper › Lock screen;
/// the surface never infers them from the data, because "turned off" and "nothing to show" look
/// identical from the outside.
public enum LockScreenWidget: String, Codable, CaseIterable, Identifiable, Sendable {
    case calendar
    case weather
    case music
    case glances

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .calendar: return "Calendar"
        case .weather: return "Weather"
        case .music: return "Now playing"
        case .glances: return "Glances"
        }
    }

    public var detail: String {
        switch self {
        case .calendar: return "The date plus the next events up to three."
        case .weather: return "Temperature and place, as KatiKati reports them."
        case .music: return "Title and artist of what is playing."
        case .glances: return "Small capsules for weather and the next event."
        }
    }
}

public struct LockScreenSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var detail: LockScreenDetail
    /// Ordered like `LockScreenWidget.allCases` so the saved file and its diff stay stable.
    public var widgets: [LockScreenWidget]

    public init(
        enabled: Bool = false,
        detail: LockScreenDetail = .busyOnly,
        widgets: [LockScreenWidget] = LockScreenWidget.allCases
    ) {
        self.enabled = enabled
        self.detail = detail
        self.widgets = widgets
    }

    public func shows(_ widget: LockScreenWidget) -> Bool { widgets.contains(widget) }

    private enum CodingKeys: String, CodingKey { case enabled, detail, widgets }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        let raw = try container.decodeIfPresent(String.self, forKey: .detail) ?? ""
        detail = LockScreenDetail(rawValue: raw) ?? .busyOnly
        if let saved = try container.decodeIfPresent([String].self, forKey: .widgets) {
            // An empty list means the user turned every card off and must stay empty.
            let wanted = Set(saved.compactMap(LockScreenWidget.init(rawValue:)))
            widgets = LockScreenWidget.allCases.filter { wanted.contains($0) }
        } else {
            // Files written before the cards were selectable had all of them.
            widgets = LockScreenWidget.allCases
        }
    }
}

public final class LockScreenSettingsStore {
    private let url: URL
    public init(url: URL) { self.url = url }

    public func load() -> LockScreenSettings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(LockScreenSettings.self, from: data)
        else { return LockScreenSettings() }
        return settings
    }

    public func save(_ settings: LockScreenSettings) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
    }
}

/// Draws a lock-screen card stack over the login window.
///
/// macOS has no third-party lock-screen widget API, so this is the technique KatiKati's cards use,
/// with the two halves that actually make it work:
///
/// * a panel whose `canBecomeVisibleWithoutLogin` is set — AppKit suppresses other windows while
///   the session is locked, whatever their level;
/// * the panel pinned into a private SkyLight space created at absolute level 300/400, the layers
///   the system's own lock-screen widgets live in. A space at the default level 0 is a desktop
///   space: its windows stay under `loginwindow`'s shield and appear only as the unlock animation
///   fades it, which is the one-second flash this replaces.
///
/// It is an overlay, not the real lock UI — Fast User Switching and FileVault preboot do not show
/// it, which is why every show re-reads the console session instead of trusting a notification.
///
/// The surface is transparent and card-only, and the cards sit in the middle band: the system draws
/// its clock above and the avatar, name and password field below, so anything else would cover
/// something the user needs to read or type into.
public final class LockScreenController {
    public private(set) var settings: LockScreenSettings
    private let settingsStore: LockScreenSettingsStore
    private let bridge: BridgeHost
    private let overlaySpace = OverlaySpaceHost.make()
    private var panels: [NSPanel] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var started = false
    /// True only while the surface is actually on the lock screen. Kept separately from
    /// `panels.isEmpty` because panels outlive a hide (they are reused, and staying in the private
    /// space is what keeps their pin), so "we have panels" does not mean "we are showing".
    private var isShowing = false

    public init(bridge: BridgeHost, settingsURL: URL) {
        self.bridge = bridge
        settingsStore = LockScreenSettingsStore(url: settingsURL)
        settings = settingsStore.load()
    }

    public var isEnabled: Bool { settings.enabled }

    /// Dev-only entry point for `--lock-screen-preview`: draws the surface without a locked
    /// session. Rendering, pinning and the log line are the real path; only the session test is
    /// skipped, so a live check can prove the compositing without stranding the machine locked.
    public func previewForLiveCheck() {
        NSLog("lockscreen: preview requested")
        show()
    }

    /// Returns the surface to whatever the session says after a preview.
    public func endPreview() {
        syncToSession()
    }

    public func start() {
        guard !started else { return }
        started = true
        let center = DistributedNotificationCenter.default()
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            distributedObservers.append(center.addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] _ in
                self?.syncToSession()
            })
        }
        // A bridge change re-renders the surface while it is up, without waiting for a re-lock.
        // Only while it is up: KatiKati republishes every 20 s, and refreshing on "we have panels"
        // put the cards back over the desktop seconds after an unlock.
        distributedObservers.append(center.addObserver(
            forName: BridgeContract.katiKatiChanged, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, self.isShowing else { return }
            self.show()
        })
        syncToSession()
    }

    public func stop() {
        guard started else { return }
        started = false
        let center = DistributedNotificationCenter.default()
        distributedObservers.forEach { center.removeObserver($0) }
        distributedObservers.removeAll()
        closePanels()
        overlaySpace?.tearDown()
    }

    public func update(_ mutate: (inout LockScreenSettings) -> Void) {
        var next = settings
        mutate(&next)
        settings = next
        try? settingsStore.save(next)
        syncToSession()
    }

    // MARK: - Session

    private enum SessionState {
        case lockedOnConsole
        case unlockedOrElsewhere

        /// Read from the session dictionary, not from a notification: a notification can arrive
        /// late, and Fast User Switching leaves the screen "locked" for a user who is not here.
        static func current() -> SessionState {
            guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else {
                return .unlockedOrElsewhere
            }
            let onConsole = session["kCGSSessionOnConsoleKey"] as? Bool ?? false
            let locked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
            return onConsole && locked ? .lockedOnConsole : .unlockedOrElsewhere
        }
    }

    private func syncToSession() {
        guard settings.enabled else { hide(); return }
        switch SessionState.current() {
        case .lockedOnConsole: show()
        case .unlockedOrElsewhere: hide()
        }
    }

    // MARK: - Panels

    private func hide() {
        panels.forEach { $0.orderOut(nil) }
        isShowing = false
    }

    private func closePanels() {
        hide()
        panels.forEach { $0.close() }
        panels.removeAll()
    }

    /// Shows (or refreshes) one panel per screen.
    ///
    /// Panels are reused while the screen set is unchanged: a new window would be a new window
    /// number and would have to be re-pinned, and KatiKati republishes the bridge every 20 s, so a
    /// rebuild-on-refresh would visibly blink the cards on every publish.
    private func show() {
        let snapshot = currentSnapshot()
        let screens = NSScreen.screens
        // "Panel is up but nothing is drawn" and "panel is behind the lock UI" look identical from
        // the outside, so the content that went into the surface is on the record too.
        NSLog("lockscreen: content rows=%d glances=%d music=%@ weather=%@ widgets=%@",
              snapshot.rows.count,
              snapshot.glances.count,
              snapshot.nowPlaying?.title == nil ? "no" : "yes",
              snapshot.weather?.temperatureCelsius == nil ? "no" : "yes",
              settings.widgets.map(\.rawValue).joined(separator: ","))
        if panels.count != screens.count { closePanels() }
        if panels.isEmpty { panels = screens.map(makePanel(for:)) }

        var numbers: [Int] = []
        for (panel, screen) in zip(panels, screens) {
            // A fresh hosting view per refresh keeps the cards live without a rebuild; SwiftUI
            // diffs the same value and the window never leaves the private space.
            panel.contentView = NSHostingView(
                rootView: LockScreenSurfaceView(snapshot: snapshot, widgets: settings.widgets)
            )
            if panel.frame != screen.frame { panel.setFrame(screen.frame, display: true) }
            panel.orderFrontRegardless()
            if panel.windowNumber > 0 { numbers.append(panel.windowNumber) }
        }
        isShowing = true

        guard let space = overlaySpace else {
            NSLog("lockscreen: showing %d panel(s) in the desktop space (no overlay space)",
                  numbers.count)
            return
        }
        let pinned = space.pin(windowNumbers: numbers)
        NSLog("lockscreen: showing %d panel(s), overlay %@ %@", numbers.count,
              pinned ? "pinned" : "PIN FAILED", space.describe(windowNumbers: numbers))
    }

    private func makePanel(for screen: NSScreen) -> NSPanel {
        let panel = NSPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        // AppKit suppresses windows while the session is locked unless this is set; without it the
        // panel exists, is pinned, and is still never shown on the lock screen.
        panel.canBecomeVisibleWithoutLogin = true
        // Above the menu bar as well as the lock shield. The panel only exists while the screen is
        // locked (or for a preview), so sitting at the very top costs nothing.
        panel.level = NSWindow.Level(rawValue: Int(Int32.max) - 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        return panel
    }

    struct Snapshot {
        var date: String
        var rows: [LockScreenRow]
        var glances: [LockScreenGlance]
        var nowPlaying: NowPlayingSnapshot?
        var weather: WeatherSnapshot?
    }

    private func currentSnapshot() -> Snapshot {
        let now = Date()
        let katiKati = bridge.katiKatiState
        let shared = katiKati?.sharedData ?? SharedData()
        // The bridge carries data already redacted by its writer; applying the user's own detail
        // setting again is harmless and covers the case where KatiKati is not installed.
        let redacted = shared.redacted(for: settings.detail)
        let rows = LockScreenPolicy.rows(
            from: redacted.calendarEvents,
            now: now,
            detail: settings.detail
        )
        return Snapshot(
            date: Self.dayFormatter.string(from: now),
            rows: rows,
            glances: LockScreenPolicy.glances(shared: redacted, now: now),
            nowPlaying: redacted.nowPlaying,
            weather: redacted.weather
        )
    }

    /// The lock screen shows the time but not the date, so the calendar card carries it.
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter
    }()
}

// MARK: - The surface

private struct LockScreenSurfaceView: View {
    let snapshot: LockScreenController.Snapshot
    let widgets: [LockScreenWidget]

    private func shows(_ widget: LockScreenWidget) -> Bool { widgets.contains(widget) }

    var body: some View {
        VStack(spacing: 14) {
            if shows(.glances), !snapshot.glances.isEmpty { glanceRow }
            cards
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .ignoresSafeArea()
    }

    private var cards: some View {
        HStack(alignment: .top, spacing: 12) {
            if shows(.calendar) { calendarCard }
            if shows(.weather),
               let weather = snapshot.weather,
               let temperature = weather.temperatureCelsius {
                card {
                    VStack(alignment: .leading, spacing: 4) {
                        header("WEATHER")
                        Text("\(Int(temperature.rounded()))°")
                            .font(.system(size: 34, weight: .light))
                        if let place = weather.place {
                            Text(place)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                        }
                    }
                }
            }
            if shows(.music),
               let playing = snapshot.nowPlaying,
               let title = playing.title {
                card {
                    VStack(alignment: .leading, spacing: 3) {
                        header("NOW PLAYING")
                        Text(title)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        if let artist = playing.artist {
                            Text(artist)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .foregroundStyle(.white)
    }

    private var calendarCard: some View {
        card {
            VStack(alignment: .leading, spacing: 5) {
                header(snapshot.date)
                if snapshot.rows.isEmpty {
                    Text("No events")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    ForEach(snapshot.rows) { row in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(row.colorRGB.count >= 3
                                      ? Color(red: row.colorRGB[0], green: row.colorRGB[1], blue: row.colorRGB[2])
                                      : .white.opacity(0.5))
                                .frame(width: 6, height: 6)
                            Text(row.title)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            if let countdown = row.countdownLabel {
                                Text(countdown)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                        }
                    }
                }
            }
        }
    }

    /// The system draws the lock clock and nothing else here, so the capsules carry their own
    /// material: a translucent white fill disappears on a bright wallpaper.
    private var glanceRow: some View {
        HStack(spacing: 10) {
            ForEach(snapshot.glances) { glance in
                Label(glance.text, systemImage: glance.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .foregroundStyle(.white)
            }
        }
    }

    private func header(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white.opacity(0.6))
            .lineLimit(1)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(12)
            .frame(minWidth: 170, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
            )
    }
}
