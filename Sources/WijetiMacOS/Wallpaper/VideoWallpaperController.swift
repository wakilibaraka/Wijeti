import AppKit
import AVFoundation
import CoreGraphics
import CoreMediaIO
import IOKit.ps
import WijetiCore

/// Runs the live video wallpaper: one desktop-level surface per display, a playlist that can
/// advance on a timer, and the guards that stop playback when the picture is not being looked
/// at or the machine needs the cycles back.
///
/// The still-picture engine (`WallpaperEngine`) keeps its own file and its own restore path.
/// The two never run at once: enabling video turns the still mode off, and the controller
/// refuses to paint while it is on.
@MainActor
final class VideoWallpaperController {
    private let store: DesktopVideoSettingsStore
    private(set) var settings: DesktopVideoSettings
    private var surfaces: [String: VideoWallpaperSurface] = [:]
    /// Per-display cursor for `independent`; unused by the sharing arrangements.
    private var displayIndex: [String: Int] = [:]
    private var globalIndex = 0
    private var advanceTimer: Timer?
    private var guardTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    /// The popover's "play anyway" override; lasts until the app quits.
    private var overrideActive = false
    static let overrideKey = "wallpaper.video.override"

    private(set) var conditions = MachineConditions()
    private(set) var lastReasons: [PauseReason] = []
    private(set) var currentTitle: String?
    /// True when the user paused by hand. Guard pauses do not set this.
    private(set) var isPaused = false
    /// True whenever frames are stopped, whoever stopped them.
    private(set) var playbackPaused = false
    private var lastLoggedPaused: Bool?

    /// Called whenever the visible state changes, so the pane can redraw its status line.
    var onStateChange: (() -> Void)?
    /// The same change, broadcast so a pane that is not the controller's owner can follow it.
    nonisolated static let didChangeNotification = Notification.Name("com.wijeti.videoWallpaperDidChange")

    private func notifyChange() {
        onStateChange?()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    /// The download cache. Optional so the controller stays constructible in contexts (and
    /// tests) that never download anything.
    private let cache: VideoCacheManager?

    /// Test seam: when false the controller still owns the settings and playlist but creates no
    /// desktop windows. Production always leaves this true.
    private let paintsSurfaces: Bool

    init(store: DesktopVideoSettingsStore, cache: VideoCacheManager? = nil, paintsSurfaces: Bool = true) {
        self.store = store
        self.cache = cache
        self.paintsSurfaces = paintsSurfaces
        settings = store.load()
        overrideActive = AppDefaults.current.bool(forKey: Self.overrideKey)
    }

    // MARK: - Lifecycle

    func start() {
        installObservers()
        if settings.isEnabled { rebuildSurfaces() }
        restartTimers()
    }

    func stop() {
        advanceTimer?.invalidate()
        advanceTimer = nil
        guardTimer?.invalidate()
        guardTimer = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspace.removeObserver($0) }
        workspaceObservers.removeAll()
        NSLog("video wallpaper: stopping %d surface(s)", surfaces.count)
        surfaces.values.forEach { $0.teardown() }
        surfaces.removeAll()
        NSLog("video wallpaper: stopped")
        currentTitle = nil
    }

    var isEnabled: Bool { settings.isEnabled }

    func setEnabled(_ enabled: Bool) {
        guard settings.isEnabled != enabled else { return }
        settings.isEnabled = enabled
        persist()
        if enabled {
            rebuildSurfaces()
        } else {
            surfaces.values.forEach { $0.teardown() }
            surfaces.removeAll()
            isPaused = false
            currentTitle = nil
            lastReasons = []
        }
        restartTimers()
        notifyChange()
    }

    // MARK: - Settings

    func update(_ mutate: (inout DesktopVideoSettings) -> Void) {
        mutate(&settings)
        persist()
        if settings.isEnabled {
            rebuildSurfaces()
            restartTimers()
        }
        notifyChange()
    }

    /// The playlist the engine actually plays: imported Aerial/live entries first, then the
    /// user's own folder in name order. The folder is rescanned on every rebuild, so a file
    /// dropped into it appears without an import step.
    var resolvedPlaylist: [WallpaperVideo] {
        var items = Array(settings.playlist)
        if let path = settings.videosFolder, !path.isEmpty {
            let folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            let known = Set(items.map(\.url))
            items += LocalVideoLibrary.videos(in: folder).filter { !known.contains($0.url) }
        }
        // Only mp4/HLS feeds can be played by AVPlayer; RTSP and YouTube need an external tool
        // and are kept in settings for reference instead of breaking the playlist.
        let knownFeeds = Set(items.map(\.url))
        items += settings.feeds
            .filter { !$0.kind.needsExternalTool }
            .map(\.video)
            .filter { !knownFeeds.contains($0.url) }
        if settings.playbackSource == .cache, let cache {
            items = items.map { video in
                guard !video.isLive else { return video }
                var copy = video
                copy.url = cache.playbackURL(for: video.url)
                return copy
            }
        }
        return items
    }

    var playlistCount: Int { resolvedPlaylist.count }

    func next() { advance(by: 1, animated: true) }
    func previous() { advance(by: -1, animated: true) }

    /// Manual pause from the pane. A manual pause also clears the "play anyway" override,
    /// so the guards get their say again on resume.
    func toggleManualPause() {
        setManualPaused(!isPaused)
    }

    /// Sets the manual pause to a known state, so a repeated automation command never flips it.
    func setManualPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        if !paused { overrideActive = false }
        AppDefaults.current.set(overrideActive, forKey: Self.overrideKey)
        applyPlaybackState(animated: false)
        NSLog("video wallpaper: manual pause %@", paused ? "on" : "off")
        notifyChange()
    }

    /// "Play anyway": ignores the guards for this session.
    func overrideGuards() {
        overrideActive.toggle()
        AppDefaults.current.set(overrideActive, forKey: Self.overrideKey)
        if overrideActive { isPaused = false }
        applyPlaybackState(animated: false)
        notifyChange()
    }

    var isOverriding: Bool { overrideActive }

    // MARK: - Surfaces

    private func rebuildSurfaces() {
        guard paintsSurfaces else { return }
        let screens = NSScreen.screens
        let keys = Set(screens.map(Self.key(for:)))
        for (key, surface) in surfaces where !keys.contains(key) {
            surface.teardown()
            surfaces.removeValue(forKey: key)
            displayIndex.removeValue(forKey: key)
        }
        let displays = screens.map { DisplayGeometry(id: Self.key(for: $0), frame: $0.frame) }
        for screen in screens {
            let key = Self.key(for: screen)
            if surfaces[key] == nil {
                surfaces[key] = VideoWallpaperSurface(screen: screen, displayID: key)
            }
            surfaces[key]?.show()
            guard let display = displays.first(where: { $0.id == key }),
                  let slice = DisplayTopology.slice(for: display, among: displays, arrangement: settings.arrangement)
            else { continue }
            guard let video = video(forDisplay: key) else { continue }
            present(video, on: key, slice: slice, animated: false)
        }
        NSLog("video wallpaper: ready %d display(s), %d video(s), arrangement %@",
              surfaces.count, resolvedPlaylist.count, settings.arrangement.rawValue)
        evaluateGuards()
    }

    private func video(forDisplay key: String) -> WallpaperVideo? {
        let playlist = resolvedPlaylist
        guard !playlist.isEmpty else { return nil }
        let index: Int
        switch settings.arrangement {
        case .independent:
            index = displayIndex[key] ?? globalIndex
        case .cloned, .mirrored, .spanned:
            index = globalIndex
        }
        return playlist[((index % playlist.count) + playlist.count) % playlist.count]
    }

    private func present(_ video: WallpaperVideo, on key: String, slice: DisplaySlice, animated: Bool) {
        guard let surface = surfaces[key] else { return }
        surface.present(
            video,
            rate: settings.clampedRate,
            rotation: settings.clampedRotation,
            slice: slice,
            transition: animated ? settings.transition : .cut,
            transitionDuration: settings.transitionDuration,
            paused: isPaused || playbackPaused
        )
        if key == surfaces.keys.sorted().first { currentTitle = video.title }
        NSLog("video wallpaper: playing %@ on display %@", video.title, key)
    }

    private func applyCurrentVideo(animated: Bool) {
        let screens = NSScreen.screens
        let displays = screens.map { DisplayGeometry(id: Self.key(for: $0), frame: $0.frame) }
        for screen in screens {
            let key = Self.key(for: screen)
            guard let display = displays.first(where: { $0.id == key }),
                  let slice = DisplayTopology.slice(for: display, among: displays, arrangement: settings.arrangement),
                  let video = video(forDisplay: key)
            else { continue }
            present(video, on: key, slice: slice, animated: animated)
        }
        notifyChange()
    }

    private func advance(by offset: Int, animated: Bool) {
        guard !resolvedPlaylist.isEmpty else { return }
        globalIndex += offset
        for key in displayIndex.keys {
            displayIndex[key, default: 0] += offset
        }
        applyCurrentVideo(animated: animated)
        restartAdvanceTimer()
    }

    // MARK: - Timers

    private func restartTimers() {
        // A headless scene apply (tests) must not schedule guards or read the camera.
        guard paintsSurfaces else { return }
        restartAdvanceTimer()
        guardTimer?.invalidate()
        guardTimer = nil
        guard settings.isEnabled else { return }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.evaluateGuards() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        guardTimer = timer
        evaluateGuards()
    }

    /// An explicit advance always restarts the interval; the interval also restarts after a
    /// guard-driven resume so a paused desktop does not jump the moment it is uncovered.
    private func restartAdvanceTimer() {
        advanceTimer?.invalidate()
        advanceTimer = nil
        guard settings.isEnabled, settings.autoAdvance else { return }
        let timer = Timer(timeInterval: settings.clampedInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.autoAdvanceFired() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        advanceTimer = timer
    }

    private func autoAdvanceFired() {
        guard settings.isEnabled, !resolvedPlaylist.isEmpty else { return }
        if isPaused, !settings.advanceWhilePaused { return }
        advance(by: 1, animated: true)
    }

    // MARK: - Guards

    /// Applies the guard decision without resampling the machine, for a manual pause or an
    /// override press.
    private func applyPlaybackState(animated: Bool) {
        let shouldPlay = PlaybackGuard.shouldPlay(
            guards: settings.guards,
            conditions: conditions,
            manuallyPaused: isPaused,
            overrideActive: overrideActive
        )
        playbackPaused = !shouldPlay
        for surface in surfaces.values { surface.setPaused(!shouldPlay) }
    }

    private func evaluateGuards() {
        guard settings.isEnabled else { return }
        conditions = MachineConditions(
            onBattery: Self.onBatteryPower(),
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalPressure: Self.isUnderThermalPressure,
            cameraInUse: CameraActivity.isCameraInUse,
            coverage: sampleCoverage()
        )
        let newReasons = PlaybackGuard.reasons(guards: settings.guards, conditions: conditions)
        let shouldPlay = PlaybackGuard.shouldPlay(
            guards: settings.guards,
            conditions: conditions,
            manuallyPaused: isPaused,
            overrideActive: overrideActive
        )
        let newPlaybackPaused = !shouldPlay
        let changed = newReasons != lastReasons || newPlaybackPaused != playbackPaused
        lastReasons = newReasons
        playbackPaused = newPlaybackPaused
        for surface in surfaces.values { surface.setPaused(newPlaybackPaused) }
        if lastLoggedPaused != newPlaybackPaused {
            lastLoggedPaused = newPlaybackPaused
            if shouldPlay {
                NSLog("video wallpaper: playing")
            } else {
                let reasons = newReasons.map(\.title).joined(separator: ", ")
                NSLog("video wallpaper: paused (%@)", reasons.isEmpty ? "manual" : reasons)
            }
        }
        if changed {
            notifyChange()
        }
    }

    /// Samples how much of the busiest display sits under normal windows.
    private func sampleCoverage() -> Double {
        let mainHeight = NSScreen.screens.first?.frame.maxY ?? 0
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var windows: [OccludingWindow] = []
        for entry in info {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  rect.width > 1, rect.height > 1,
                  let pid = entry[kCGWindowOwnerPID as String] as? Int32, pid != ownPID
            else { continue }
            let owner = entry[kCGWindowOwnerName as String] as? String ?? ""
            let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
            // CGWindow bounds are top-left origin; NSScreen frames are bottom-left.
            let converted = CGRect(x: rect.minX, y: mainHeight - rect.maxY,
                                   width: rect.width, height: rect.height)
            windows.append(OccludingWindow(frame: converted, bundleID: bundleID, ownerName: owner))
        }
        let ignored = Set(DesktopVideoUserDefaultsStrings.ignoredApps.map { $0.lowercased() })
        let reports = NSScreen.screens.map { screen in
            OcclusionCalculator.report(display: screen.frame, windows: windows, ignored: ignored)
        }
        return OcclusionCalculator.worstCoverage(reports)
    }

    static var isUnderThermalPressure: Bool {
        ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical
    }

    static func onBatteryPower() -> Bool {
        BatteryReader.isOnBatteryPower()
    }

    // MARK: - Observers

    private func installObservers() {
        guard observers.isEmpty, workspaceObservers.isEmpty else { return }
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        let reevaluate: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.settings.isEnabled else { return }
                self.rebuildSurfaces()
                self.notifyChange()
            }
        }
        workspaceObservers = [
            workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: reevaluate),
            workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: reevaluate),
            workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: reevaluate),
        ]
        observers = [
            center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: reevaluate),
            center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.evaluateGuards() }
            },
            center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.evaluateGuards() }
            },
        ]
    }

    // MARK: - Helpers

    private func persist() {
        try? store.save(settings)
    }

    private static func key(for screen: NSScreen) -> String {
        if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return number.stringValue
        }
        return screen.localizedName
    }
}

/// Per-app ignore list, shared with the pane. Stored as a plain string array so a bundle id
/// typed by hand and one picked from the coverage table behave identically.
enum DesktopVideoUserDefaultsStrings {
    static let ignoredAppsKey = "wallpaper.video.ignoredApps"
    static var ignoredApps: [String] {
        AppDefaults.current.stringArray(forKey: ignoredAppsKey) ?? []
    }
}

// MARK: - Camera

/// Whether any camera is currently capturing. Reads only the device's running state; no
/// camera permission is requested and no frames are touched.
enum CameraActivity {
    static var isCameraInUse: Bool {
        var address = CMIOObjectPropertyAddress(
            mSelector: UInt32(kCMIOHardwarePropertyDevices),
            mScope: UInt32(kCMIOObjectPropertyScopeGlobal),
            mElement: UInt32(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, &dataSize) == noErr
        else { return false }
        let count = Int(dataSize) / MemoryLayout<CMIOObjectID>.size
        guard count > 0 else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: count)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, dataSize, &used, &devices) == noErr
        else { return false }
        for device in devices.prefix(count) {
            var runningAddress = CMIOObjectPropertyAddress(
                mSelector: UInt32(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: UInt32(kCMIOObjectPropertyScopeGlobal),
                mElement: UInt32(kCMIOObjectPropertyElementMain)
            )
            var running: UInt32 = 0
            var runningUsed: UInt32 = 0
            let status = CMIOObjectGetPropertyData(device, &runningAddress, 0, nil,
                                                   UInt32(MemoryLayout<UInt32>.size), &runningUsed, &running)
            if status == noErr, running != 0 { return true }
        }
        return false
    }
}
