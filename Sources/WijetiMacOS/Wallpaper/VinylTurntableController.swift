import AppKit
import Foundation
import WijetiCore

/// Owns the Vinyl Turntable surface: settings, one full-screen layer per display, the media read
/// that feeds the label and sleeve, and the guard decision that freezes the platter.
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
    private var lastGuardSignature = "<initial>"
    private var lastPaintedAnimating: Bool?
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

    /// Frames may move only when the surface is up, no guard holds it, and the display is awake.
    var isAnimating: Bool { settings.isEnabled && lastReasons.isEmpty && !displayAsleep }

    var currentConfig: VinylSceneConfig { settings.scene }
    var currentTrack: NowPlayingRichTrack? { latestTrack }
    var sampledAt: Date { trackSampledAt }
    var artwork: NSImage? { artworkImage }
    var machineConditions: MachineConditions { conditions }
    var pauseReasons: [PauseReason] { lastReasons }
    var coverage: Double { conditions.coverage }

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
        lastReasons = PlaybackGuard.reasons(guards: settings.guards, conditions: conditions)
        let signature = lastReasons.map(\.rawValue).sorted().joined(separator: ",")
        if signature != lastGuardSignature {
            lastGuardSignature = signature
            NSLog("vinyl turntable: guards %@ coverage %.2f",
                  signature.isEmpty ? "clear" : signature, conditions.coverage)
            rescheduleTimers()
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
        let allIDs = screens.compactMap(WallpaperEngine.displayUUID(for:))
        let mainID = (NSScreen.main ?? screens.first).flatMap(WallpaperEngine.displayUUID(for:))
        let wanted = Set(VinylDisplayMode.resolved(
            mode: settings.scene.displayMode,
            chosenDisplayID: settings.scene.chosenDisplayID,
            all: allIDs,
            main: mainID
        ))
        for (uuid, surface) in surfaces where !wanted.contains(uuid) {
            surface.teardown()
            surfaces.removeValue(forKey: uuid)
        }
        for screen in screens {
            guard let uuid = WallpaperEngine.displayUUID(for: screen),
                  wanted.contains(uuid) else { continue }
            let surface = surfaces[uuid] ?? VinylTurntableSurface(
                screen: screen,
                displayID: uuid,
                bridge: bridge
            )
            surfaces[uuid] = surface
            if isAnimating != lastPaintedAnimating {
                lastPaintedAnimating = isAnimating
                NSLog("vinyl turntable: animating=%@ asleep=%@ reasons=%@",
                      isAnimating ? "1" : "0", displayAsleep ? "1" : "0",
                      lastReasons.map(\.rawValue).joined(separator: ","))
            }
            surface.update(
                config: settings.scene,
                track: latestTrack,
                artwork: artworkImage,
                sampledAt: trackSampledAt,
                animating: isAnimating
            )
            surface.show()
        }
    }

    private func teardownSurfaces() {
        surfaces.values.forEach { $0.teardown() }
        surfaces.removeAll()
    }

    // MARK: - Timers

    /// Current media poll interval, chosen from what the deck is doing and whether it is covered.
    private var desiredMediaInterval: TimeInterval {
        VinylPollPolicy.mediaInterval(
            isPlaying: latestTrack?.snapshot.isPlaying ?? false,
            covered: lastReasons.contains(.hidden)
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
    }

    /// Called when the media or guard answer changes: the poll intervals may now be different,
    /// so the timers are rebuilt only when an interval actually changes.
    private func rescheduleTimers() {
        guard paintsSurfaces, settings.isEnabled else { return }
        if guardTimerInterval != desiredGuardInterval { scheduleGuardTimer() }
        if mediaTimerInterval != desiredMediaInterval { scheduleMediaTimer() }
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
                let before = self.isAnimating
                self.sampleGuards()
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
        let interval = desiredMediaInterval
        mediaTimerInterval = interval
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.settings.isEnabled else { return }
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
        sampleGuards()
        rebuildSurfaces()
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
