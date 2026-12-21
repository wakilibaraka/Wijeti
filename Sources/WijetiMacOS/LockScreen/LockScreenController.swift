import AppKit
import SwiftUI
import WijetiCore

public struct LockScreenSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var detail: LockScreenDetail
    /// The cards to draw, in the order they stack. This is the user's order, not the enum's: the
    /// studio reorders it by dragging and the surface draws it as saved.
    public var widgets: [LockScreenWidget]
    /// Where the stack sits, and how big it is.
    public var layout: LockScreenLayout
    /// The stack's card style. Per-card overrides live in `cardStyles`.
    public var cardStyle: LockScreenCardStyle
    /// Per-card style override, keyed by `LockScreenWidget.rawValue`.
    public var cardStyles: [String: LockScreenCardStyle]
    /// Paint the active scene's base frame as the Mac's desktop picture so the native lock screen
    /// and Wijeti's desktop surface show one image, and the unlock has no seam.
    ///
    /// This is the **user's copy** that `SceneWallpaperSync` reads. A scene preset's
    /// `LockScreenThemeFacet.matchesSystemWallpaper` is the **scene's intent**; applying a facet
    /// copies that value here. Both default to `false` — a file that does not name the switch
    /// never swaps the desktop picture on its own.
    public var matchesSystemWallpaper: Bool

    public init(
        enabled: Bool = false,
        detail: LockScreenDetail = .busyOnly,
        widgets: [LockScreenWidget] = LockScreenWidget.defaultCards,
        layout: LockScreenLayout = LockScreenLayout(),
        cardStyle: LockScreenCardStyle = .frosted,
        cardStyles: [String: LockScreenCardStyle] = [:],
        matchesSystemWallpaper: Bool = false
    ) {
        self.enabled = enabled
        self.detail = detail
        self.widgets = widgets
        self.layout = layout
        self.cardStyle = cardStyle
        self.cardStyles = cardStyles
        self.matchesSystemWallpaper = matchesSystemWallpaper
    }

    public func shows(_ widget: LockScreenWidget) -> Bool { widgets.contains(widget) }

    /// The style this card is drawn in: its own override, else the stack's.
    public func style(for widget: LockScreenWidget) -> LockScreenCardStyle {
        cardStyles[widget.rawValue] ?? cardStyle
    }

    /// Adopts a scene preset's lock facet, so one tap themes the lock screen as well as the desktop.
    public mutating func apply(_ facet: LockScreenThemeFacet) {
        widgets = facet.widgets
        layout = facet.layout.clamped()
        cardStyle = facet.cardStyle
        cardStyles = facet.cardStyles
        matchesSystemWallpaper = facet.matchesSystemWallpaper
    }

    /// The facet this settings file describes, for saving it back onto a preset.
    public var themeFacet: LockScreenThemeFacet {
        LockScreenThemeFacet(
            widgets: widgets,
            layout: layout,
            cardStyle: cardStyle,
            cardStyles: cardStyles,
            matchesSystemWallpaper: matchesSystemWallpaper
        )
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, detail, widgets, layout
        case cardStyle, cardStyles, matchesSystemWallpaper
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        let raw = try container.decodeIfPresent(String.self, forKey: .detail) ?? ""
        detail = LockScreenDetail(rawValue: raw) ?? .busyOnly
        if let saved = try container.decodeIfPresent([String].self, forKey: .widgets) {
            // An empty list means the user turned every card off and must stay empty. Otherwise the
            // saved order is kept exactly — it is the stack order — minus unknown names and
            // duplicates, so a hand-edited file cannot draw a card twice.
            var seen: Set<LockScreenWidget> = []
            widgets = saved
                .compactMap(LockScreenWidget.init(rawValue:))
                .filter { seen.insert($0).inserted }
        } else {
            // Files written before the cards were selectable had all of them.
            widgets = LockScreenWidget.defaultCards
        }
        // Clamped on the way in: a hand-edited file must not park the cards off-screen.
        layout = (try container.decodeIfPresent(LockScreenLayout.self, forKey: .layout) ?? LockScreenLayout())
            .clamped()
        // Unknown style names fall back to the stack default rather than dropping the whole
        // settings file: a card drawn in the wrong style is a small problem, losing the layout is
        // a big one.
        cardStyle = LockScreenCardStyle(
            rawValue: (try container.decodeIfPresent(String.self, forKey: .cardStyle)) ?? ""
        ) ?? .frosted
        var styles: [String: LockScreenCardStyle] = [:]
        if let raw = try container.decodeIfPresent([String: String].self, forKey: .cardStyles) {
            for (key, value) in raw {
                guard LockScreenWidget(rawValue: key) != nil,
                      let style = LockScreenCardStyle(rawValue: value) else { continue }
                styles[key] = style
            }
        }
        cardStyles = styles
        matchesSystemWallpaper = try container.decodeIfPresent(
            Bool.self, forKey: .matchesSystemWallpaper
        ) ?? false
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
/// The surface is deliberately transparent and card-only, and the cards sit wherever the user put
/// them (within limits that keep them clear of the clock and the password field).
public final class LockScreenController {
    public private(set) var settings: LockScreenSettings
    private let settingsStore: LockScreenSettingsStore
    private let bridge: BridgeHost
    /// The fallback when no one publishes a track: the system's own Now Playing, read one-shot
    /// through the bundled MediaRemote adapter. See `NowPlayingProbe`.
    private let nowPlayingProbe: NowPlayingProbe
    private let overlaySpace = OverlaySpaceHost.make()
    private var panels: [NSPanel] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var started = false
    /// True only while the surface is actually on the lock screen. Kept separately from
    /// `panels.isEmpty` because panels outlive a hide (they are reused, and staying in the private
    /// space is what keeps their pin), so "we have panels" does not mean "we are showing".
    private var isShowing = false

    public init(bridge: BridgeHost, settingsURL: URL, nowPlayingProbe: NowPlayingProbe = NowPlayingProbe()) {
        self.bridge = bridge
        self.nowPlayingProbe = nowPlayingProbe
        settingsStore = LockScreenSettingsStore(url: settingsURL)
        settings = settingsStore.load()
        // A read that lands after the surface is up redraws it, so the track appears a moment
        // after the lock instead of on the next one. Only while showing: an unlock must stay clean.
        nowPlayingProbe.onUpdate = { [weak self] _ in
            guard let self, self.isShowing else { return }
            self.show()
        }
    }

    public var isEnabled: Bool { settings.enabled }

    /// Called after a settings write, so the desktop picture can follow the match switch without
    /// the lock screen knowing anything about wallpaper.
    public var onSettingsChange: (() -> Void)?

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
        next.layout = next.layout.clamped()
        settings = next
        try? settingsStore.save(next)
        syncToSession()
        onSettingsChange?()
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
        switch SessionState.current() {
        case .lockedOnConsole:
            bridge.publishScreenLocked(true)
            guard settings.enabled else { hide(); return }
            show()
        case .unlockedOrElsewhere:
            bridge.publishScreenLocked(false)
            guard settings.enabled else { hide(); return }
            hide()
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
        NSLog("lockscreen: content rows=%d glances=%d music=%@ weather=%@ widgets=%@ anchor=%.2f,%.2f scale=%.2f style=%@",
              snapshot.rows.count,
              snapshot.glances.count,
              snapshot.nowPlaying?.title == nil ? "no" : "yes",
              snapshot.weather?.temperatureCelsius == nil ? "no" : "yes",
              settings.widgets.map(\.rawValue).joined(separator: ","),
              settings.layout.anchorX,
              settings.layout.anchorY,
              settings.layout.scale,
              settings.cardStyle.rawValue)
        if panels.count != screens.count { closePanels() }
        if panels.isEmpty { panels = screens.map(makePanel(for:)) }

        var numbers: [Int] = []
        for (panel, screen) in zip(panels, screens) {
            let surfaceView = LockScreenSurfaceView(
                snapshot: snapshot,
                widgets: settings.widgets,
                layout: settings.layout,
                cardStyle: settings.cardStyle,
                cardStyles: settings.cardStyles
            )
            if let existing = panel.contentView as? NSHostingView<LockScreenSurfaceView> {
                existing.rootView = surfaceView
            } else {
                panel.contentView = NSHostingView(rootView: surfaceView)
            }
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

    /// The live values the surface draws. Public to the app so the studio previews the real thing
    /// rather than a mock.
    public func currentSnapshot() -> LockScreenSnapshot {
        let now = Date()
        let shared = bridge.sharedData
        // The bridge carries data already redacted by its writer; applying the user's own detail
        // setting again is harmless and covers the case where KatiKati is not installed.
        let redacted = shared.redacted(for: settings.detail)
        let eventRows = LockScreenPolicy.rows(
            from: redacted.calendarEvents,
            now: now,
            detail: settings.detail
        )
        // Holiday dates are public, so they keep their names even in busy-only detail, and they
        // are merged in time order with the user's own events rather than listed after them.
        let rows = LockScreenPolicy.merging(
            eventRows,
            with: HolidayCalendar.rows(from: now),
            limit: 3
        )
        // Music: the bridge while KatiKati is actually running, otherwise the system's own Now
        // Playing. The bridge file outlives its writer, so a closed KatiKati would leave the last
        // track frozen on the lock screen; its pid is checked rather than the file trusted.
        let bridgeTrack = bridge.katiKatiStatus() == .running ? redacted.nowPlaying : nil
        let track = (bridgeTrack?.title?.isEmpty == false) ? bridgeTrack : nowPlayingProbe.snapshot()
        return LockScreenSnapshot(
            date: Self.dayFormatter.string(from: now),
            rows: rows,
            glances: LockScreenPolicy.glances(shared: redacted, now: now),
            nowPlaying: track,
            weather: redacted.weather,
            battery: BatteryReader.reading(),
            nextEvent: LockScreenSnapshot.nextEvent(in: rows)
        )
    }

    /// The lock screen shows the time but not the date, so the calendar card carries it.
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter
    }()
}
