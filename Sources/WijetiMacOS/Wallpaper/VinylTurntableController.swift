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
            guard let snapshot = bridge.katiKatiState?.sharedData.nowPlaying,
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
        let live = Set(screens.compactMap(WallpaperEngine.displayUUID(for:)))
        for (uuid, surface) in surfaces where !live.contains(uuid) {
            surface.teardown()
            surfaces.removeValue(forKey: uuid)
        }
        for screen in screens {
            guard let uuid = WallpaperEngine.displayUUID(for: screen) else { continue }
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

    private func syncTimers() {
        guard paintsSurfaces else { return }
        guard settings.isEnabled else {
            mediaTimer?.invalidate()
            mediaTimer = nil
            guardTimer?.invalidate()
            guardTimer = nil
            return
        }
        if guardTimer == nil {
            sampleGuards()
            let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.settings.isEnabled else { return }
                    let before = self.isAnimating
                    self.sampleGuards()
                    if self.isAnimating != before || self.lastReasons.isEmpty == false {
                        self.rebuildSurfaces()
                    }
                }
            }
            timer.tolerance = 0.4
            RunLoop.main.add(timer, forMode: .common)
            guardTimer = timer
        }
        if mediaTimer == nil {
            let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.settings.isEnabled else { return }
                    if self.readTrack() { self.rebuildSurfaces() }
                }
            }
            timer.tolerance = 0.4
            RunLoop.main.add(timer, forMode: .common)
            mediaTimer = timer
        }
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
