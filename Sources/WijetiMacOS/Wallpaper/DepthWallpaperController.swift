import AppKit
import Foundation
import WijetiCore

/// Coordinates Wijeti's 4-layer Depth Wallpaper Surfaces, Time-of-Day Scheduler,
/// Layer 3 Companion HUDs, and Interactive Bottom-Center Music Dock across displays.
@MainActor
final class DepthWallpaperController {
    static let didChangeNotification = Notification.Name("com.wijeti.depthWallpaperDidChange")

    private let bridge: BridgeHost
    private let settingsStore: DepthWallpaperSettingsStore
    private let customPackStore: DepthCustomPackStore
    private let nowPlayingProbe: NowPlayingProbe

    private(set) var settings: DepthWallpaperSettings
    private(set) var builtInPacks: [DepthScenePack] = []
    private var catalogRootURL: URL?

    /// Test seam: when false the controller still resolves and persists settings but creates no
    /// desktop windows. Production always leaves this true.
    private let paintsSurfaces: Bool

    private var surfaces: [String: DepthWallpaperSurface] = [:]
    private var companionWindows: [String: DepthCompanionWindow] = [:]
    private var musicDockWindows: [String: MusicDockWindow] = [:]

    private var transitionTimer: Timer?
    private var mediaTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var latestTrack: NowPlayingRichTrack?

    var onStateChange: (() -> Void)?
    /// Set by the host while another surface owns now-playing (the Vinyl turntable). The dock is
    /// ordered out rather than deleted, so it returns the moment that surface stops.
    var hideMusicDockOverride: (() -> Bool)?

    init(
        bridge: BridgeHost,
        settingsDirectory: URL,
        nowPlayingProbe: NowPlayingProbe = NowPlayingProbe(),
        paintsSurfaces: Bool = true
    ) {
        self.bridge = bridge
        self.paintsSurfaces = paintsSurfaces
        self.settingsStore = DepthWallpaperSettingsStore(
            url: settingsDirectory.appendingPathComponent("DepthWallpaper.json")
        )
        self.customPackStore = DepthCustomPackStore.standard(settingsDirectory: settingsDirectory)
        self.nowPlayingProbe = nowPlayingProbe
        self.settings = settingsStore.load()
        loadBuiltInCatalog()

        nowPlayingProbe.onRichUpdate = { [weak self] track in
            Task { @MainActor in
                self?.latestTrack = track
                self?.refreshCompanions()
            }
        }
    }

    // MARK: - Lifecycle

    func start() {
        installObservers()
        if settings.hasActiveDisplays {
            rebuildAll(animated: false)
        }
        syncMediaPolling()
    }

    func stop() {
        transitionTimer?.invalidate()
        transitionTimer = nil
        mediaTimer?.invalidate()
        mediaTimer = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceObservers.removeAll()
        teardownWindows()
        NSLog("depth wallpaper: stopped")
    }

    var isEnabled: Bool { settings.hasActiveDisplays }

    func setEnabled(_ enabled: Bool) {
        guard settings.isEnabled != enabled || (!enabled && !settings.locallyEnabledDisplays.isEmpty) else { return }
        if !enabled { settings.locallyEnabledDisplays.removeAll() }
        settings.isEnabled = enabled
        persist()
        if enabled {
            rebuildAll(animated: false)
        } else {
            transitionTimer?.invalidate()
            transitionTimer = nil
            teardownWindows()
        }
        syncMediaPolling()
        notifyChange()
    }

    /// Sets a phase on one display, or on every display when `uuid` is nil.
    ///
    /// A single display needs a scene preset because the shared `phaseOverride` has no display
    /// dimension. The existing preset's other facets are kept; only the phase (and pack) change.
    func setPhase(_ phase: DepthPhaseKind?, forDisplayUUID uuid: String?) {
        guard let uuid, settings.arrangement == .independent else {
            update({
                $0.phaseOverride = phase
                $0.scrubberMinutes = nil
            }, animated: true)
            return
        }
        let packID = settings.packID(forDisplayUUID: uuid)
        let existing = settings.preset(forDisplayUUID: uuid)
        let preset = WholeMacScenePreset(
            id: existing?.id ?? "display-\(uuid)",
            name: existing?.name ?? (pack(forID: packID)?.name ?? "Display Scene"),
            swatchHex: existing?.swatchHex ?? "#38BDF8",
            packId: packID,
            phaseMode: phase?.rawValue ?? "",
            minutes: existing?.minutes ?? settings.scrubberMinutes ?? 559,
            clock: existing?.clock ?? settings.clockStyle,
            dockTheme: existing?.dockTheme ?? settings.companions.musicDockTheme,
            installedWidgetIDs: existing?.installedWidgetIDs ?? [],
            lock: existing?.lock,
            backgroundEngine: existing?.backgroundEngine ?? .depth,
            video: existing?.video,
            vinyl: existing?.vinyl,
            schemaVersion: existing?.schemaVersion ?? 1
        )
        update({ $0.apply(preset, toDisplay: uuid) }, animated: true)
    }

    func update(_ mutate: (inout DepthWallpaperSettings) -> Void, animated: Bool = false) {
        mutate(&settings)
        persist()
        if settings.hasActiveDisplays {
            rebuildAll(animated: animated)
        } else {
            teardownWindows()
            transitionTimer?.invalidate()
            transitionTimer = nil
        }
        syncMediaPolling()
        notifyChange()
    }

    // MARK: - Packs & Resolution

    var allPacks: [DepthScenePack] {
        builtInPacks + settings.customPacks
    }

    func pack(forID id: String) -> DepthScenePack? {
        allPacks.first(where: { $0.id == id }) ?? allPacks.first
    }

    func activePhase(forDisplayUUID uuid: String, at date: Date = Date()) -> DepthScenePhase? {
        guard let pack = pack(forID: settings.packID(forDisplayUUID: uuid)) else { return nil }
        let preset = settings.preset(forDisplayUUID: uuid)
        // A per-display preset with an empty phase follows the sun for that display.
        let overridePhase = preset == nil
            ? settings.phaseOverride
            : preset.flatMap { DepthPhaseKind(rawValue: $0.phaseMode) }
        return pack.resolvedPhase(
            at: date,
            overridePhase: overridePhase,
            overrideMinutes: preset?.minutes ?? settings.scrubberMinutes,
            latitude: settings.latitude,
            longitude: settings.longitude
        )
    }

    /// Lays every surface and dock out `elapsed` seconds into an unlock reveal.
    ///
    /// One clock for all displays: the reveal is a session event, not a per-screen one, and a dock
    /// arriving at a different rate from the clock beside it would read as two animations.
    func setArrival(elapsed: Double, choreography: LockToDesktopChoreography) {
        let dock = choreography.musicDock.value(
            at: elapsed,
            total: choreography.totalDuration
        )
        for surface in surfaces.values {
            surface.setArrival(elapsed: elapsed, choreography: choreography)
        }
        for dockWindow in musicDockWindows.values {
            dockWindow.setArrivalOffset(CGFloat(dock))
        }
    }

    /// The base frame this display's scene is showing, as a file on disk.
    ///
    /// The same URL the desktop surface loads, so the lock screen, the desktop surface and this
    /// answer can never disagree about which picture is up.
    func sceneBaseURL(forDisplayUUID uuid: String, at date: Date = Date()) -> URL? {
        guard let phase = activePhase(forDisplayUUID: uuid, at: date) else { return nil }
        return resolveAssetURL(phase.baseUrl)
    }

    /// Every connected display's active base frame, keyed by display UUID.
    func sceneBaseURLs(at date: Date = Date()) -> [String: URL] {
        var result: [String: URL] = [:]
        for screen in NSScreen.screens {
            guard let uuid = WallpaperEngine.displayUUID(for: screen),
                  settings.isEnabled(onDisplay: uuid),
                  let url = sceneBaseURL(forDisplayUUID: uuid, at: date) else { continue }
            result[uuid] = url
        }
        return result
    }

    /// Bounding rects (Depth Clock + Music Dock) in display-local top-left coords for snap guides.
    func snapFrames(forDisplayUUID uuid: String) -> [CGRect] {
        guard settings.isEnabled(onDisplay: uuid) else { return [] }
        var rects: [CGRect] = []
        if let surface = surfaces[uuid] {
            rects.append(surface.clockFrameInDisplayTopLeft)
        }
        if let dock = musicDockWindows[uuid], let dockRect = dock.dockFrameInDisplayTopLeft {
            rects.append(dockRect)
        }
        return rects
    }

    // MARK: - Custom Photos & Packs

    func importCustomSinglePhoto(from sourceURL: URL, name: String? = nil, completion: @escaping (Result<DepthScenePack, Error>) -> Void) {
        let packID = "custom-\(UUID().uuidString.prefix(8).lowercased())"
        let displayName = name?.isEmpty == false ? name! : sourceURL.deletingPathExtension().lastPathComponent
        let storeRoot = customPackStore.root
        let maskTemp = FileManager.default.temporaryDirectory
            .appendingPathComponent("wijeti-mask-\(UUID().uuidString).png")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                _ = try ImageSegmenter.generateMask(from: sourceURL, to: maskTemp)
                let store = DepthCustomPackStore(root: storeRoot)
                let pack = try store.saveCustomPack(
                    id: packID,
                    name: displayName,
                    phases: [(phase: .day, baseSource: sourceURL, maskSource: maskTemp)]
                )
                try? FileManager.default.removeItem(at: maskTemp)
                Task { @MainActor in
                    guard let self else { return }
                    self.update({
                        $0.customPacks.append(pack)
                        $0.activePackID = pack.id
                    }, animated: true)
                    completion(.success(pack))
                }
            } catch {
                try? FileManager.default.removeItem(at: maskTemp)
                Task { @MainActor in completion(.failure(error)) }
            }
        }
    }

    func importCustomPhaseFolder(from folderURL: URL, completion: @escaping (Result<DepthScenePack, Error>) -> Void) {
        let packID = "custom-\(UUID().uuidString.prefix(8).lowercased())"
        let displayName = folderURL.lastPathComponent
        let storeRoot = customPackStore.root

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            do {
                let entries = (try? fm.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)) ?? []
                let imageExts = Set(["jpg", "jpeg", "png", "heic", "tiff", "webp"])
                let phaseMap: [(DepthPhaseKind, [String])] = [
                    (.sunrise, ["sunrise", "dawn"]),
                    (.day, ["day", "midday", "noon"]),
                    (.sunset, ["sunset", "golden", "dusk"]),
                    (.night, ["night", "midnight"]),
                ]

                var resolved: [(phase: DepthPhaseKind, baseSource: URL, maskSource: URL?)] = []
                var tempMasks: [URL] = []
                defer { tempMasks.forEach { try? fm.removeItem(at: $0) } }

                for (phase, aliases) in phaseMap {
                    let base = entries.first { url in
                        let ext = url.pathExtension.lowercased()
                        guard imageExts.contains(ext) else { return false }
                        let stem = url.deletingPathExtension().lastPathComponent.lowercased()
                        guard !stem.contains("mask") else { return false }
                        return aliases.contains { stem == $0 || stem == "\($0)-base" || stem.hasPrefix("\($0)_") }
                    }
                    guard let base else { continue }

                    let explicitMask = entries.first { url in
                        url.pathExtension.lowercased() == "png" &&
                        aliases.contains {
                            let stem = url.deletingPathExtension().lastPathComponent.lowercased()
                            return stem == "\($0)-mask" || stem == "\($0)_mask" || stem == "\($0)mask"
                        }
                    }

                    let maskURL: URL
                    if let explicitMask {
                        maskURL = explicitMask
                    } else {
                        let generated = fm.temporaryDirectory.appendingPathComponent("wijeti-mask-\(UUID().uuidString).png")
                        _ = try ImageSegmenter.generateMask(from: base, to: generated)
                        tempMasks.append(generated)
                        maskURL = generated
                    }
                    resolved.append((phase: phase, baseSource: base, maskSource: maskURL))
                }

                // Fallback: if filenames aren't phase-named, import up to 4 sorted images into sunrise/day/sunset/night.
                if resolved.isEmpty {
                    let sorted = entries
                        .filter { imageExts.contains($0.pathExtension.lowercased()) && !$0.lastPathComponent.lowercased().contains("mask") }
                        .sorted { $0.lastPathComponent < $1.lastPathComponent }
                    let order: [DepthPhaseKind] = sorted.count == 1 ? [.day] : [.sunrise, .day, .sunset, .night]
                    for (idx, base) in sorted.prefix(4).enumerated() {
                        let generated = fm.temporaryDirectory.appendingPathComponent("wijeti-mask-\(UUID().uuidString).png")
                        _ = try ImageSegmenter.generateMask(from: base, to: generated)
                        tempMasks.append(generated)
                        resolved.append((phase: order[idx], baseSource: base, maskSource: generated))
                    }
                }

                guard !resolved.isEmpty else {
                    throw ImageSegmenter.SegmentationError.unreadableImage(folderURL)
                }

                let store = DepthCustomPackStore(root: storeRoot)
                let pack = try store.saveCustomPack(id: packID, name: displayName, phases: resolved)
                Task { @MainActor in
                    guard let self else { return }
                    self.update({
                        $0.customPacks.append(pack)
                        $0.activePackID = pack.id
                    }, animated: true)
                    completion(.success(pack))
                }
            } catch {
                Task { @MainActor in completion(.failure(error)) }
            }
        }
    }

    func applyManualMask(from maskURL: URL, toCustomPackID packID: String) throws {
        guard let index = settings.customPacks.firstIndex(where: { $0.id == packID }) else { return }
        var pack = settings.customPacks[index]
        let dir = try customPackStore.validatedDirectory(forPackID: pack.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for pIdx in pack.phases.indices {
            let dest = dir.appendingPathComponent("\(pack.phases[pIdx].phase.rawValue)-mask-manual.png")
            if FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: maskURL, to: dest)
            pack.phases[pIdx].foregroundMaskUrl = dest.path
        }
        update({ $0.customPacks[index] = pack }, animated: true)
    }

    func deleteCustomPack(id: String) {
        customPackStore.deletePack(id: id)
        update { s in
            s.customPacks.removeAll { $0.id == id }
            for (uuid, preset) in s.displayPresets where preset.packId == id {
                s.clearPreset(forDisplay: uuid)
            }
            if s.activePackID == id {
                s.activePackID = DepthWallpaperSettings.defaultPackID
            }
            for (uuid, assigned) in s.displaySceneAssignments where assigned == id {
                s.displaySceneAssignments.removeValue(forKey: uuid)
            }
        }
    }

    // MARK: - Rendering

    private func rebuildAll(animated: Bool) {
        guard paintsSurfaces else { return }
        let screens = NSScreen.screens
        let activeUUIDs = Set(screens.compactMap(WallpaperEngine.displayUUID(for:)).filter { settings.isEnabled(onDisplay: $0) })

        for (uuid, surface) in surfaces where !activeUUIDs.contains(uuid) {
            surface.teardown()
            surfaces.removeValue(forKey: uuid)
        }
        for (uuid, comp) in companionWindows where !activeUUIDs.contains(uuid) {
            comp.teardown()
            companionWindows.removeValue(forKey: uuid)
        }
        for (uuid, dock) in musicDockWindows where !activeUUIDs.contains(uuid) {
            dock.teardown()
            musicDockWindows.removeValue(forKey: uuid)
        }

        let now = Date()
        // The shared arrangements need every display's rectangle as well as the one it is painting:
        // a spanned scene is one picture cropped per screen, so a surface cannot work out its own
        // crop without the others.
        let displays: [DisplayGeometry] = screens.compactMap { screen in
            WallpaperEngine.displayUUID(for: screen).map {
                DisplayGeometry(id: $0, frame: screen.frame)
            }
        }
        for screen in screens {
            guard let uuid = WallpaperEngine.displayUUID(for: screen), activeUUIDs.contains(uuid) else { continue }
            let preset = settings.preset(forDisplayUUID: uuid)
            let surface = surfaces[uuid] ?? DepthWallpaperSurface(screen: screen, displayID: uuid)
            surfaces[uuid] = surface

            let slice = displays.first { $0.id == uuid }.flatMap {
                DisplayTopology.slice(for: $0, among: displays, arrangement: settings.arrangement)
            }
            if let phase = activePhase(forDisplayUUID: uuid, at: now),
               let baseURL = resolveAssetURL(phase.baseUrl) {
                let maskURL = phase.foregroundMaskUrl.flatMap(resolveAssetURL(_:))
                surface.present(
                    baseURL: baseURL,
                    maskURL: maskURL,
                    clockTint: phase.clockTint,
                    style: preset?.clock ?? settings.clockStyle,
                    scrubberMinutes: preset?.minutes ?? settings.scrubberMinutes,
                    animated: animated,
                    slice: slice
                )
                surface.show()
            }
        }

        refreshCompanions()
        armTransitionTimer(from: now)
        NSLog("depth wallpaper: ready %d display(s), arrangement %@",
              surfaces.count, settings.arrangement.rawValue)
    }

    private var isMusicDockSuppressed: Bool { hideMusicDockOverride?() ?? false }

    /// Re-lays the companion windows without touching the scene, for a host that changed which
    /// surface owns a role (Vinyl turning on or off).
    func refreshCompanionSurfaces() {
        refreshCompanions()
    }

    func isMusicDockVisible(onDisplay uuid: String) -> Bool {
        guard !isMusicDockSuppressed else { return false }
        guard settings.companions.showMusicDock, settings.isEnabled(onDisplay: uuid) else { return false }
        return settings.companions.displayPolicy == .allDisplays
            || (NSScreen.main ?? NSScreen.screens.first).flatMap(WallpaperEngine.displayUUID(for:)) == uuid
    }

    private func refreshCompanions() {
        guard settings.hasActiveDisplays else { return }
        let screens = NSScreen.screens
        let mainUUID = (NSScreen.main ?? screens.first).flatMap(WallpaperEngine.displayUUID(for:))
        let snapshot = buildCompanionSnapshot()
        let liveTrack = currentLiveTrack()

        for screen in screens {
            guard let uuid = WallpaperEngine.displayUUID(for: screen) else { continue }
            let wantsCompanion = settings.isEnabled(onDisplay: uuid)
                && (settings.companions.displayPolicy == .allDisplays || uuid == mainUUID)

            if wantsCompanion {
                let comp = companionWindows[uuid] ?? DepthCompanionWindow(screen: screen, displayID: uuid)
                companionWindows[uuid] = comp
                comp.update(settings: settings.companions, snapshot: snapshot)

                if isMusicDockSuppressed {
                    musicDockWindows[uuid]?.teardown()
                    musicDockWindows.removeValue(forKey: uuid)
                } else {
                    let dock = musicDockWindows[uuid] ?? makeMusicDock(for: screen, uuid: uuid)
                    musicDockWindows[uuid] = dock
                    var companions = settings.companions
                    if let preset = settings.preset(forDisplayUUID: uuid) { companions.musicDockTheme = preset.dockTheme }
                    dock.update(settings: companions, liveTrack: liveTrack)
                }
            } else {
                companionWindows[uuid]?.teardown()
                companionWindows.removeValue(forKey: uuid)
                musicDockWindows[uuid]?.teardown()
                musicDockWindows.removeValue(forKey: uuid)
            }
        }
    }

    private func makeMusicDock(for screen: NSScreen, uuid: String) -> MusicDockWindow {
        let dock = MusicDockWindow(screen: screen, displayID: uuid)
        dock.onCommand = { [weak self] cmd in
            self?.nowPlayingProbe.sendCommand(cmd)
        }
        dock.onSeek = { [weak self] seconds in
            self?.nowPlayingProbe.seek(toSeconds: seconds)
        }
        dock.onDragPositionEnded = { [weak self] normPoint in
            self?.update { $0.companions.musicDockCustomPosition = normPoint }
        }
        return dock
    }

    private func currentLiveTrack() -> NowPlayingRichTrack? {
        if let probed = latestTrack ?? nowPlayingProbe.track(maxAge: 2) {
            return probed
        }
        if let bridged = bridge.katiKatiState?.sharedData.nowPlaying,
           let title = bridged.title, !title.isEmpty {
            return NowPlayingRichTrack(snapshot: bridged, artworkData: nil)
        }
        return nil
    }

    private func buildCompanionSnapshot() -> DepthCompanionSnapshot {
        let weather = bridge.katiKatiState?.sharedData.weather
        let battery = BatteryReader.reading()
        return DepthCompanionSnapshot(
            temperatureCelsius: weather?.temperatureCelsius,
            weatherSymbol: Self.sfSymbol(forCondition: weather?.condition),
            weatherCondition: weather?.condition,
            batteryPercent: battery?.percent,
            batteryCharging: battery?.isCharging ?? false
        )
    }

    private static func sfSymbol(forCondition raw: String?) -> String {
        guard let text = raw?.lowercased(), !text.isEmpty else { return "sun.max.fill" }
        if text.contains("thunder") || text.contains("storm") { return "cloud.bolt.rain.fill" }
        if text.contains("snow") || text.contains("sleet") { return "cloud.snow.fill" }
        if text.contains("rain") || text.contains("drizzle") || text.contains("shower") { return "cloud.rain.fill" }
        if text.contains("fog") || text.contains("mist") || text.contains("haze") { return "cloud.fog.fill" }
        if text.contains("partly") { return "cloud.sun.fill" }
        if text.contains("cloud") || text.contains("overcast") { return "cloud.fill" }
        return "sun.max.fill"
    }

    private func teardownWindows() {
        surfaces.values.forEach { $0.teardown() }
        surfaces.removeAll()
        companionWindows.values.forEach { $0.teardown() }
        companionWindows.removeAll()
        musicDockWindows.values.forEach { $0.teardown() }
        musicDockWindows.removeAll()
    }

    // MARK: - Scheduling & Observers

    private func armTransitionTimer(from now: Date) {
        transitionTimer?.invalidate()
        guard settings.hasActiveDisplays, settings.phaseOverride == nil, settings.scrubberMinutes == nil else { return }

        var earliest: Date?
        for screen in NSScreen.screens {
            guard let uuid = WallpaperEngine.displayUUID(for: screen),
                  settings.isEnabled(onDisplay: uuid), settings.preset(forDisplayUUID: uuid) == nil,
                  let pack = pack(forID: settings.packID(forDisplayUUID: uuid)),
                  let next = pack.nextTransitionDate(after: now, latitude: settings.latitude, longitude: settings.longitude)
            else { continue }
            if earliest == nil || next < earliest! {
                earliest = next
            }
        }
        guard let nextDate = earliest else { return }
        let delay = max(5, nextDate.timeIntervalSince(now) + 1)
        transitionTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.rebuildAll(animated: true) }
        }
    }

    private func syncMediaPolling() {
        // A headless scene apply (tests) must not spawn the media probe.
        guard paintsSurfaces else { return }
        if settings.hasActiveDisplays && settings.companions.showMusicDock {
            if mediaTimer == nil { startMediaPolling() }
        } else {
            mediaTimer?.invalidate()
            mediaTimer = nil
        }
    }

    private func startMediaPolling() {
        mediaTimer?.invalidate()
        _ = nowPlayingProbe.track(maxAge: 0)
        mediaTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self,
                      self.settings.hasActiveDisplays,
                      self.settings.companions.showMusicDock else { return }
                _ = self.nowPlayingProbe.track(maxAge: 1.8)
                self.refreshCompanions()
            }
        }
        mediaTimer?.tolerance = 0.5
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        let nc = NotificationCenter.default
        observers = [
            nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.settings.hasActiveDisplays else { return }
                    self.rebuildAll(animated: false)
                }
            },
        ]
        workspaceObservers = [
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.settings.hasActiveDisplays else { return }
                    self.rebuildAll(animated: true)
                }
            },
        ]
    }

    // MARK: - Catalog & Asset Resolution

    private func loadBuiltInCatalog() {
        let candidates = catalogCandidateRoots()
        for root in candidates {
            let manifest = root.appendingPathComponent("catalog/wallpapers.json")
            let altManifest = root.appendingPathComponent("wallpapers.json")
            let url = FileManager.default.fileExists(atPath: manifest.path) ? manifest : altManifest
            if let data = try? Data(contentsOf: url),
               let packs = try? DepthWallpaperCatalogDocument.decodeDepthPacks(from: data),
               !packs.isEmpty {
                builtInPacks = packs
                catalogRootURL = root
                NSLog("depth wallpaper: catalog loaded %d built-in pack(s)", packs.count)
                return
            }
        }
        NSLog("depth wallpaper: catalog loaded 0 built-in pack(s)")
    }

    private func catalogCandidateRoots() -> [URL] {
        var roots: [URL] = []
        if let res = Bundle.main.resourceURL {
            roots.append(res)
        }
        var walk = Bundle.main.bundleURL.deletingLastPathComponent()
        for _ in 0..<5 {
            roots.append(walk)
            walk.deleteLastPathComponent()
        }
        roots.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Wallpaper
            .deletingLastPathComponent() // WijetiMacOS
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // Repo root
        roots.append(sourceRoot)
        return roots
    }

    func resolveAssetURL(_ raw: String) -> URL? {
        if raw.hasPrefix("/") {
            let url = URL(fileURLWithPath: raw)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        if let root = catalogRootURL {
            let candidate = root.appendingPathComponent(raw)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        if let res = Bundle.main.resourceURL {
            let candidate = res.appendingPathComponent(raw)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    private func persist() {
        try? settingsStore.save(settings)
    }

    private func notifyChange() {
        onStateChange?()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}
