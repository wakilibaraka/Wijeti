import AppKit
import Foundation
import WijetiCore

/// Owns the Vinyl Turntable surface: settings, one full-screen layer per chosen display, the media
/// read that feeds the label and sleeve, and the guard decision that freezes the platter.
///
/// The media reader is the app's shared `NowPlayingProbe`. This controller polls it like the Depth
/// Music Dock does and never touches `probe.onRichUpdate`, which the Depth controller already owns;
/// one probe, one adapter process.
@MainActor
final class VinylTurntableController {
    static let didChangeNotification = Notification.Name("com.wijeti.vinylTurntableDidChange")

    private let bridge: BridgeHost
    private let store: VinylSettingsStore
    private let nowPlayingProbe: NowPlayingProbe
    /// Test seam: resolve and persist settings, create no windows, start no timers.
    private let paintsSurfaces: Bool

    private(set) var settings: VinylSettings
    private var surfaces: [String: VinylTurntableSurface] = [:]

    private var mediaTimer: Timer?
    private var guardTimer: Timer?
    private var mediaTimerInterval: TimeInterval = 0
    private var guardTimerInterval: TimeInterval = 0
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    private var latestTrack: NowPlayingRichTrack?
    /// When `latestTrack`'s elapsed value was read, so the tonearm can extrapolate between polls.
    private var trackSampledAt = Date()
    private var artworkData: Data?
    private var artworkImage: NSImage?
    private var conditions = MachineConditions()
    private var displayAsleep = false
    /// Pause reasons per display, because coverage is measured per display. A covered second
    /// screen must not freeze a deck the user is looking at.
    private var reasonsByDisplay: [String: [PauseReason]] = [:]
    private var lastGuardSignature = "<initial>"
    private var lastLoggedPollSignature = "<initial>"
    private var lastPaintedAnimating: [String: Bool] = [:]
    /// The pause reasons of the display the panel speaks for (the main deck, else the first).
    private(set) var lastReasons: [PauseReason] = []

    var onStateChange: (() -> Void)?

    init(
        bridge: BridgeHost,
        settingsDirectory: URL,
        nowPlayingProbe: NowPlayingProbe,
        paintsSurfaces: Bool = true
    ) {
        self.bridge = bridge
        self.nowPlayingProbe = nowPlayingProbe
        self.paintsSurfaces = paintsSurfaces
        self.store = VinylSettingsStore(
            url: settingsDirectory.appendingPathComponent("Vinyl.json")
        )
        self.settings = store.load()
    }

    // MARK: - Read-only state

    var isEnabled: Bool { settings.isEnabled }

    /// Frames may move only when every deck is up, no guard holds it, and the display is awake.
    var isAnimating: Bool { settings.isEnabled && lastReasons.isEmpty && !displayAsleep }

    /// The same answer for one deck.
    func isAnimating(for displayID: String) -> Bool {
        settings.isEnabled
            && (reasonsByDisplay[displayID] ?? []).isEmpty
            && !displayAsleep
    }

    var currentConfig: VinylSceneConfig { settings.scene }
    var currentTrack: NowPlayingRichTrack? { latestTrack }
    var sampledAt: Date { trackSampledAt }
    var artwork: NSImage? { artworkImage }
    var machineConditions: MachineConditions { conditions }
    var pauseReasons: [PauseReason] { lastReasons }
    var coverage: Double { conditions.coverage(for: primaryDisplayID) }

    /// The display the panel's status line speaks for.
    private var primaryDisplayID: String? {
        let screens = NSScreen.screens
        let allIDs = screens.compactMap(WallpaperEngine.displayUUID(for:))
        let mainID = mainDisplayScreen(screens).flatMap(WallpaperEngine.displayUUID(for:))
        return VinylDisplayMode.resolved(
            mode: settings.scene.displayMode,
            chosenDisplayID: settings.scene.chosenDisplayID,
            all: allIDs,
            main: mainID
        ).first
    }

    /// The displays that should carry a deck right now.
    private func liveDisplayIDs() -> [String] {
        let screens = NSScreen.screens
        let allIDs = screens.compactMap(WallpaperEngine.displayUUID(for:))
        let mainID = mainDisplayScreen(screens).flatMap(WallpaperEngine.displayUUID(for:))
        return VinylDisplayMode.resolved(
            mode: settings.scene.displayMode,
            chosenDisplayID: settings.scene.chosenDisplayID,
            all: allIDs,
            main: mainID
        )
    }

    /// The physical main display: the screen at the origin of the display space. `NSScreen.main`
    /// is the screen of the key window, which in an accessory app can be a second monitor.
    private func mainDisplayScreen(_ screens: [NSScreen]) -> NSScreen? {
        screens.first { $0.frame.origin == .zero } ?? NSScreen.main ?? screens.first
    }

    /// True when every deck is covered by windows, so no media read can be seen.
    private var isCovered: Bool {
        let ids = liveDisplayIDs()
        guard !ids.isEmpty else { return false }
        return ids.allSatisfy { reasonsByDisplay[$0]?.contains(.hidden) ?? false }
    }

    // MARK: - Lifecycle

    func start() {
        installObservers()
        if settings.isEnabled {
            readTrack()
            sampleGuards()
            rebuildSurfaces()
        }
        syncTimers()
        NSLog("vinyl turntable: started (%@)", settings.isEnabled ? "on" : "off")
    }

    func stop() {
        mediaTimer?.invalidate()
        mediaTimer = nil
        guardTimer?.invalidate()
        guardTimer = nil
        mediaTimerInterval = 0
        guardTimerInterval = 0
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspace.removeObserver($0) }
        workspaceObservers.removeAll()
        teardownSurfaces()
        NSLog("vinyl turntable: stopped")
    }

    func setEnabled(_ enabled: Bool) {
        guard settings.isEnabled != enabled else { return }
        settings.isEnabled = enabled
        if enabled {
            sampleGuards()
            readTrack()
            rebuildSurfaces()
        } else {
            teardownSurfaces()
        }
        persist()
        syncTimers()
        notifyChange()
    }

    func update(_ mutate: (inout VinylSettings) -> Void) {
        mutate(&settings)
        if settings.isEnabled {
            sampleGuards()
            readTrack()
            rebuildSurfaces()
        }
        persist()
        syncTimers()
        notifyChange()
    }

    func setVariant(_ variant: VinylSceneVariant) {
        update { $0.scene.variant = variant }
    }

    // MARK: - Media

    /// Reads the media sources. Returns true when the surface needs a repaint, so an unchanged
    /// paused reading does not rebuild the scene every poll.
    @discardableResult
    private func readTrack() -> Bool {
        let probed = nowPlayingProbe.track(maxAge: 1.8)
        let bridged: NowPlayingRichTrack? = {
            guard let snapshot = bridge.sharedData.nowPlaying,
                  let title = snapshot.title, !title.isEmpty else { return nil }
            return NowPlayingRichTrack(snapshot: snapshot, artworkData: nil)
        }()
        let next = probed ?? bridged
        // Re-anchor only when the reading actually changed: a repeat of the same elapsed value
        // means the adapter has not answered yet, and moving the anchor would jump the arm.
        let changed = latestTrack?.snapshot != next?.snapshot
        if changed { trackSampledAt = Date() }
        latestTrack = next
        let artworkChanged = applyArtwork(next?.artworkData)
        if changed || artworkChanged { rescheduleTimers() }
        // Only on a track change, so the hero preview and the inspector follow the record without
        // posting on every poll.
        if changed {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
        return changed || artworkChanged
    }

    /// Returns true when the artwork actually changed.
    private func applyArtwork(_ data: Data?) -> Bool {
        guard data != artworkData else { return false }
        artworkData = data
        artworkImage = data.flatMap(NSImage.init(data:))
        return true
    }

    // MARK: - Guards

    private func sampleGuards() {
        conditions = DesktopGuardSampler.conditions()
        let wanted = liveDisplayIDs()
        var next: [String: [PauseReason]] = [:]
        for id in wanted {
            next[id] = PlaybackGuard.reasons(
                guards: settings.guards, conditions: conditions, displayID: id
            )
        }
        reasonsByDisplay = next
        // The panel speaks for the main deck: its reasons, or the union when no deck is up.
        let primary = wanted.first
        let chosen = primary.flatMap { next[$0] } ?? []
        lastReasons = chosen.isEmpty && primary == nil
            ? PlaybackGuard.reasons(guards: settings.guards, conditions: conditions)
            : chosen

        let signature = wanted.sorted().map { id in
            let reasons = (next[id] ?? []).map(\.rawValue).sorted().joined(separator: "+")
            return "\(id.suffix(6)):\(reasons)"
        }.joined(separator: ",")
        if signature != lastGuardSignature {
            lastGuardSignature = signature
            let coverageText = wanted.compactMap { id -> String? in
                guard let value = conditions.displayCoverage[id] else { return nil }
                return String(format: "%@ %.2f", String(id.suffix(6)), value)
            }.joined(separator: " ")
            NSLog("vinyl turntable: guards %@ coverage %@",
                  signature.isEmpty ? "clear" : signature,
                  coverageText.isEmpty ? String(format: "%.2f", conditions.coverage) : coverageText)
        }
    }

    // MARK: - Surfaces

    private func rebuildSurfaces() {
        guard paintsSurfaces else { return }
        guard settings.isEnabled else {
            teardownSurfaces()
            return
        }
        let screens = NSScreen.screens
        let wanted = Set(liveDisplayIDs())
        for (uuid, surface) in surfaces where !wanted.contains(uuid) {
            surface.teardown()
            surfaces.removeValue(forKey: uuid)
            lastPaintedAnimating.removeValue(forKey: uuid)
        }
        for screen in screens {
            guard let uuid = WallpaperEngine.displayUUID(for: screen),
                  wanted.contains(uuid) else { continue }
            let surface = surfaces[uuid] ?? {
                let created = VinylTurntableSurface(
                    screen: screen,
                    displayID: uuid,
                    bridge: bridge
                )
                created.setTransportHandler { [weak self] command in
                    self?.nowPlayingProbe.sendCommand(command)
                }
                return created
            }()
            surfaces[uuid] = surface
            let displayAnimating = isAnimating(for: uuid)
            if lastPaintedAnimating[uuid] != displayAnimating {
                lastPaintedAnimating[uuid] = displayAnimating
                NSLog("vinyl turntable: animating=%@ asleep=%@ display=%@ reasons=%@",
                      displayAnimating ? "1" : "0", displayAsleep ? "1" : "0",
                      String(uuid.suffix(6)),
                      (reasonsByDisplay[uuid] ?? []).map(\.rawValue).joined(separator: ","))
            }
            surface.update(
                config: settings.scene,
                track: latestTrack,
                artwork: artworkImage,
                sampledAt: trackSampledAt,
                animating: displayAnimating
            )
            surface.show()
        }
    }

    private func teardownSurfaces() {
        surfaces.values.forEach { $0.teardown() }
        surfaces.removeAll()
        lastPaintedAnimating.removeAll()
    }

    // MARK: - Timers

    /// Current media poll interval. Zero means no media timer: a covered deck reads nothing.
    private var desiredMediaInterval: TimeInterval {
        VinylPollPolicy.mediaInterval(
            isPlaying: latestTrack?.snapshot.isPlaying ?? false,
            covered: isCovered
        )
    }

    private var desiredGuardInterval: TimeInterval {
        VinylPollPolicy.guardInterval(reasons: lastReasons)
    }

    private func syncTimers() {
        guard paintsSurfaces else { return }
        guard settings.isEnabled else {
            mediaTimer?.invalidate()
            mediaTimer = nil
            guardTimer?.invalidate()
            guardTimer = nil
            mediaTimerInterval = 0
            guardTimerInterval = 0
            return
        }
        if guardTimer == nil || guardTimerInterval != desiredGuardInterval {
            scheduleGuardTimer()
        }
        if mediaTimer == nil || mediaTimerInterval != desiredMediaInterval {
            scheduleMediaTimer()
        }
        logPollSignatureIfChanged()
    }

    /// Called when the media or guard answer changes: the poll intervals may now be different,
    /// so the timers are rebuilt only when an interval actually changes.
    private func rescheduleTimers() {
        guard paintsSurfaces, settings.isEnabled else { return }
        if guardTimerInterval != desiredGuardInterval { scheduleGuardTimer() }
        if mediaTimerInterval != desiredMediaInterval { scheduleMediaTimer() }
        logPollSignatureIfChanged()
    }

    private func logPollSignatureIfChanged() {
        let media = String(format: "%.0fs", desiredMediaInterval)
        let guardText = String(format: "%.0fs", desiredGuardInterval)
        let signature = "\(media)|\(guardText)|\(isCovered)"
        guard signature != lastLoggedPollSignature else { return }
        lastLoggedPollSignature = signature
        NSLog("vinyl turntable: poll media=%@ guard=%@ covered=%@",
              desiredMediaInterval > 0 ? media : "suspended", guardText, isCovered ? "1" : "0")
    }

    /// One-shot timers: each fire does its work, then schedules the next fire at the interval the
    /// policy now asks for. That is how a covered or paused deck wakes the machine less often.
    private func scheduleGuardTimer() {
        guardTimer?.invalidate()
        let interval = desiredGuardInterval
        guardTimerInterval = interval
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.settings.isEnabled else { return }
                // The one-shot timer has fired: clear it so `syncTimers` below schedules the next.
                self.guardTimer = nil
                self.guardTimerInterval = 0
                let wasCovered = self.isCovered
                if wasCovered { NSLog("vinyl turntable: guard tick (covered)") }
                let before = self.isAnimating
                self.sampleGuards()
                // Coming out from under the windows: the media read was suspended, so read once
                // now instead of showing an old track until the next media tick.
                if wasCovered && !self.isCovered {
                    self.readTrack()
                }
                if self.isAnimating != before || self.lastReasons.isEmpty == false {
                    self.rebuildSurfaces()
                }
                self.syncTimers()
            }
        }
        timer.tolerance = min(0.4, interval * 0.15)
        RunLoop.main.add(timer, forMode: .common)
        guardTimer = timer
    }

    private func scheduleMediaTimer() {
        mediaTimer?.invalidate()
        mediaTimer = nil
        let interval = desiredMediaInterval
        mediaTimerInterval = interval
        guard interval > 0 else { return }
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.settings.isEnabled else { return }
                // The one-shot timer has fired: clear it so `syncTimers` below schedules the next.
                self.mediaTimer = nil
                self.mediaTimerInterval = 0
                if self.readTrack() { self.rebuildSurfaces() }
                self.syncTimers()
            }
        }
        timer.tolerance = min(0.4, interval * 0.15)
        RunLoop.main.add(timer, forMode: .common)
        mediaTimer = timer
    }

    private func installObservers() {
        guard observers.isEmpty, workspaceObservers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.settings.isEnabled else { return }
                    self.sampleGuards()
                    self.rebuildSurfaces()
                }
            },
            center.addObserver(
                forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.guardStateChanged() }
            },
            center.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.guardStateChanged() }
            },
        ]
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            workspace.addObserver(
                forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.displayAsleep = true
                    self.rebuildSurfaces()
                }
            },
            workspace.addObserver(
                forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.displayAsleep = false
                    self.guardStateChanged()
                }
            },
        ]
    }

    private func guardStateChanged() {
        guard settings.isEnabled else { return }
        let wasCovered = isCovered
        sampleGuards()
        if wasCovered && !isCovered { readTrack() }
        rebuildSurfaces()
        rescheduleTimers()
    }

    // MARK: - Persistence

    private func persist() {
        try? store.save(settings)
    }

    private func notifyChange() {
        onStateChange?()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}
