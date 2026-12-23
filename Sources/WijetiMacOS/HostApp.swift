import AppKit
import Foundation
import WijetiCore

/// Mutable launch state shared with the supervisor's argument builder.
///
/// The server reads both of these only when it starts (`--login-shell` and `-d`), so they are
/// held by reference rather than captured by value: a change made while the app runs has to be
/// visible to the *next* launch for the restart to pick it up.
final class ServerFlags {
    var loginShell = false
    var widgetDirectory: URL

    init(widgetDirectory: URL) {
        self.widgetDirectory = widgetDirectory
    }
}

/// Everything the UI layers (tray menu, preferences, AppleScript) drive.
///
/// Settings are deliberately **not** written to `WidgetSettings.json` here: the widget
/// server owns that file and rewrites it on every store change. Instead changes go over
/// the message bus as `WIDGET_SETTINGS_CHANGED`, exactly as the server itself does when it
/// replays settings at startup — one writer, and every open widget re-renders.
public final class HostApp {
    public let platform: AppKitPlatform
    public let bridge: BridgeHost
    public let coordinator: ScreenCoordinator
    public let supervisor: ServerSupervisor
    /// The desktop picture. Off unless `Wallpaper.json` says otherwise, so an existing install
    /// looks the same after this ships.
    public let wallpaper: WallpaperEngine
    /// The lock-screen card stack. Off unless `LockScreen.json` says otherwise.
    public let lockScreen: LockScreenController
    /// The studio that designs those cards and where they sit. Built on first open, never at
    /// launch: it reads the bridge and polls it while it is up, and most runs never show it.
    public lazy var lockScreenStudio = LockScreenStudioWindowController(host: self)
    /// Live video wallpapers. Its own settings file and its own desktop windows; enabling it
    /// turns the still-picture engine off, and vice versa.
    let videoWallpaper: VideoWallpaperController
    /// One reader for the system's now-playing track, shared by the Depth Music Dock and the
    /// menu bar. Each extra probe would spawn its own adapter process.
    private let mediaProbe: NowPlayingProbe
    /// MediaRemote's own change stream, so a track change is heard, not polled for.
    private var nowPlayingEvents: NowPlayingEventStream?
    /// 4-layer depth wallpapers, customizable Depth Clock, Companion HUD, and Music Dock.
    let depthWallpaper: DepthWallpaperController
    /// The Vinyl turntable surface: three rooms, a live record, and a tonearm bound to the same
    /// now-playing read the Music Dock uses.
    let vinylTurntable: VinylTurntableController
    /// Dynamic `.heic` packs (Solar, Time, Appearance) played directly by Wijeti's scheduler.
    let dynamicWallpaper: DynamicWallpaperController
    /// On-disk cache for downloaded aerial scenes, shared with the catalogue UI.
    let videoCache: VideoCacheManager
    /// The optional 7-zone HUD drawn above the wallpaper and below the desktop icons.
    let overlay: OverlayController
    /// Paints the active scene's base frame as the desktop picture, so the native lock screen and
    /// Wijeti's desktop surface show one image.
    let sceneWallpaper: SceneWallpaperSync
    /// The displays the app is looking at, shared by the studio and the Displays tab so a chosen
    /// monitor means the same thing everywhere.
    let topology: ScreenTopologyMonitor
    /// Settles the desktop layers when the screen unlocks, so the first second after unlock
    /// belongs to the scene instead of a jump cut.
    let lockToDesktop: LockToDesktopTransitionController

    public internal(set) var state = WidgetStateResponse(widgets: [:], settings: [:], screens: [])
    public private(set) var loginShell: Bool
    public private(set) var port: Int?

    /// Replays the first-run tour. The app delegate owns the onboarding window; the library's
    /// embedded Settings pane needs a way to reach it, and before this it got an empty closure.
    public var onShowOnboarding: (() -> Void)?

    public var onStateChange: ((WidgetStateResponse) -> Void)?
    /// Posted when the system now-playing reading changes, so the menu bar redraws immediately.
    public nonisolated static let nowPlayingDidChangeNotification =
        Notification.Name("com.wijeti.nowPlayingDidChange")
    public var onServerStarted: ((Int) -> Void)?
    public var onServerStopped: (() -> Void)?
    public var onStatus: ((String) -> Void)?

    public private(set) var widgetDirectory: URL
    private let settingsDirectory: URL
    private let pollInterval: TimeInterval
    private let flags: ServerFlags
    private let socket = HostSocket()
    private let serverAuthToken = HostSocket.generateAuthToken()
    private var pollTimer: Timer?
    /// The user's own video playlist, held while a scene owns the background so leaving the
    /// scene restores it instead of silently destroying their library.
    private var manualVideoRestore: [WallpaperVideo]?
    private var pollInFlight = false
    private var lastLocalChange = Date.distantPast

    @MainActor
    public init(
        platform: AppKitPlatform,
        widgetDirectory: URL,
        settingsDirectory: URL,
        port requestedPort: Int?,
        loginShell: Bool,
        pollInterval: TimeInterval,
        buildsDesktopSurfaces: Bool = true
    ) {
        self.platform = platform
        self.widgetDirectory = widgetDirectory
        self.settingsDirectory = settingsDirectory
        self.pollInterval = pollInterval
        self.loginShell = loginShell
        flags = ServerFlags(widgetDirectory: widgetDirectory)
        flags.loginShell = loginShell

        coordinator = ScreenCoordinator(
            argvPath: platform.serverExecutable.path,
            authToken: serverAuthToken,
            openExternal: { platform.openExternal($0) },
            // Keep the layout beside the other settings so an isolated `--settings` run does
            // not read or overwrite the user's real `widget-layout.json`.
            layoutStore: WidgetLayoutStore(
                url: settingsDirectory.appendingPathComponent("widget-layout.json")
            )
        )
        // Drops are staged next to the settings, not inside the widget folder: a widget's own
        // source directory stays exactly what the user installed.
        let dropDelivery = WidgetDropDelivery(
            widgetDirectory: widgetDirectory,
            dropsDirectory: settingsDirectory.appendingPathComponent("WidgetDrops", isDirectory: true)
        )
        coordinator.dropHandler = { payload, reply in
            reply(dropDelivery.deliver(payload))
        }
        let bridge = BridgeHost()
        self.bridge = bridge
        bridge.startHeartbeat()
        NativeFeeds.shared.start(bridge: bridge)
        wallpaper = WallpaperEngine(
            bridge: bridge,
            settingsURL: settingsDirectory.appendingPathComponent("Wallpaper.json"),
            captureURL: settingsDirectory.appendingPathComponent("WallpaperCapture.json")
        )
        MusicWallpaperController.shared.start(wallpaper: wallpaper)
        mediaProbe = NowPlayingProbe()
        mediaProbe.onRichUpdate = { _ in
            NotificationCenter.default.post(
                name: HostApp.nowPlayingDidChangeNotification,
                object: nil
            )
        }
        lockScreen = LockScreenController(
            bridge: bridge,
            settingsURL: settingsDirectory.appendingPathComponent("LockScreen.json"),
            nowPlayingProbe: mediaProbe
        )
        let videoStore = DesktopVideoSettingsStore(
            url: settingsDirectory.appendingPathComponent("DesktopVideo.json")
        )
        let cache = VideoCacheManager(
            directory: settingsDirectory.appendingPathComponent("VideoCache", isDirectory: true),
            quotaBytes: videoStore.load().clampedCacheQuota
        )
        videoCache = cache
        videoWallpaper = VideoWallpaperController(
            store: videoStore, cache: cache, paintsSurfaces: buildsDesktopSurfaces
        )
        depthWallpaper = DepthWallpaperController(
            bridge: bridge,
            settingsDirectory: settingsDirectory,
            nowPlayingProbe: mediaProbe,
            paintsSurfaces: buildsDesktopSurfaces
        )
        vinylTurntable = VinylTurntableController(
            bridge: bridge,
            settingsDirectory: settingsDirectory,
            nowPlayingProbe: mediaProbe,
            paintsSurfaces: buildsDesktopSurfaces
        )
        dynamicWallpaper = DynamicWallpaperController(
            bridge: bridge, settingsDirectory: settingsDirectory
        )
        dynamicWallpaper.videoController = videoWallpaper
        overlay = OverlayController(
            store: OverlayLayoutStore(url: settingsDirectory.appendingPathComponent("Overlay.json"))
        )
        sceneWallpaper = SceneWallpaperSync(
            depth: depthWallpaper,
            wallpaper: wallpaper,
            settingsDirectory: settingsDirectory
        )
        topology = ScreenTopologyMonitor()
        lockToDesktop = LockToDesktopTransitionController(depth: depthWallpaper)
        coordinator.externalSnapFramesProvider = { [weak depthWallpaper] uuid in
            MainActor.assumeIsolated { depthWallpaper?.snapFrames(forDisplayUUID: uuid) ?? [] }
        }
        // Scene modules use the same layout store and editor as native and community widgets.
        coordinator.depthModuleItemsProvider = { [weak depthWallpaper] uuid, area in
            MainActor.assumeIsolated { depthWallpaper?.editorItems(forDisplayUUID: uuid, area: area) ?? [] }
        }
        coordinator.onDepthModuleGeometryChange = { [weak depthWallpaper] _, _, _, _ in
            MainActor.assumeIsolated { depthWallpaper?.moduleLayoutDidChange() }
        }
        coordinator.onWorkAreasChanged = { [weak depthWallpaper] in
            MainActor.assumeIsolated { depthWallpaper?.moduleLayoutDidChange() }
        }
        coordinator.onDepthModuleHide = { [weak depthWallpaper] id, uuid in
            MainActor.assumeIsolated { depthWallpaper?.hideModule(moduleID: id, displayUUID: uuid) }
        }
        depthWallpaper.workAreaProvider = { [weak coordinator] uuid in
            MainActor.assumeIsolated { coordinator?.workArea(forDisplayUUID: uuid) }
        }
        depthWallpaper.moduleGeometryProvider = { [weak coordinator] id, uuid in
            MainActor.assumeIsolated { coordinator?.depthModuleGeometry(id: id, display: uuid) }
        }
        depthWallpaper.onModuleGeometryChanged = { [weak coordinator] id, geometry, uuid, area in
            MainActor.assumeIsolated {
                coordinator?.applyDepthModuleGeometry(geometry, for: id, display: uuid, area: area)
            }
        }
        depthWallpaper.onResetModuleGeometry = { [weak coordinator] uuid in
            MainActor.assumeIsolated { coordinator?.resetDepthModuleGeometry(displayUUID: uuid) }
        }
        depthWallpaper.onMusicLockChanged = { [weak coordinator] locked in
            MainActor.assumeIsolated { coordinator?.applyMusicLock(locked) }
        }
        // The protected zones and the now-playing dedup only exist while a Depth scene and its
        // Music Dock are actually on screen. Reading them through the controller keeps the
        // coordinator from owning a second copy of the settings.
        coordinator.isDepthSceneActive = { [weak depthWallpaper] in
            MainActor.assumeIsolated { depthWallpaper?.settings.isEnabled ?? false }
        }
        coordinator.isDepthSceneActiveOnDisplay = { [weak depthWallpaper] uuid in
            MainActor.assumeIsolated { depthWallpaper?.settings.isEnabled(onDisplay: uuid) ?? false }
        }
        // The big Depth clock lives in the wallpaper, so the native card layer has to know its
        // band or the calendar lands on top of it. Scene presets win over the shared style, the
        // same precedence the surface uses when it paints the clock.
        coordinator.clockExclusion = { [weak depthWallpaper] uuid, canvas in
            MainActor.assumeIsolated {
                guard let depthWallpaper, depthWallpaper.settings.isEnabled(onDisplay: uuid) else { return nil }
                let settings = depthWallpaper.settings
                let style = settings.preset(forDisplayUUID: uuid)?.clock ?? settings.clockStyle
                return style.clockExclusion(in: canvas)
            }
        }
        coordinator.isMusicDockVisibleOnDisplay = { [weak depthWallpaper] uuid in
            MainActor.assumeIsolated { depthWallpaper?.isMusicDockVisible(onDisplay: uuid) ?? false }
        }
        coordinator.isMusicDockVisible = { [weak depthWallpaper] in
            MainActor.assumeIsolated {
                guard let settings = depthWallpaper?.settings else { return false }
                return settings.isEnabled && settings.companions.showMusicDock
            }
        }
        // Vinyl owns now-playing while it is up: the standalone card goes quiet, and the dock is
        // ordered out rather than deleted so it comes back when Vinyl stops.
        coordinator.isVinylActive = { [weak vinylTurntable] in
            MainActor.assumeIsolated { vinylTurntable?.isEnabled ?? false }
        }
        depthWallpaper.hideMusicDockOverride = { [weak vinylTurntable] in
            MainActor.assumeIsolated { vinylTurntable?.isEnabled ?? false }
        }
        vinylTurntable.onStateChange = { [weak depthWallpaper] in
            depthWallpaper?.refreshCompanionSurfaces()
        }

        let serverResources = platform
        let launchFlags = flags
        supervisor = ServerSupervisor(
            basePort: requestedPort ?? platform.initialServerPort,
            executable: platform.serverExecutable,
            argumentsForPort: { port in
                [
                    serverResources.serverScript.path,
                    "-d", launchFlags.widgetDirectory.path,
                    "-p", String(port),
                    "-s", settingsDirectory.path,
                ] + (launchFlags.loginShell ? ["--login-shell"] : [])
            },
            launcher: platform.makeProcessLauncher(),
            environment: ["WIJETI_AUTH_TOKEN": serverAuthToken],
            log: { message in NSLog("%@", message) }
        )

        supervisor.onServerStarted = { [weak self] port in
            self?.serverDidStart(port: port)
        }
        supervisor.onServerStopped = { [weak self] in
            guard let self else { return }
            self.coordinator.shutdown()
            self.pollTimer?.invalidate()
            self.pollTimer = nil
            self.socket.close()
            self.port = nil
            self.pollInFlight = false
            self.onServerStopped?()
        }
        dynamicWallpaper.onWillActivate = { [weak self] in
            MainActor.assumeIsolated {
                self?.deactivateOtherWallpaperEngines(except: .dynamic)
            }
        }
    }

    // MARK: - Lifecycle

    /// Applies KatiKati's wallpaper, music-wallpaper and lock-screen preferences once.
    @MainActor
    private func applyImportedKatiKatiDefaultsIfNeeded() {
        guard let imported = KatiKatiDefaultsImporter.runIfNeeded() else { return }
        if !imported.originalURLsByDisplayUUID.isEmpty {
            wallpaper.adoptImportedOriginals(imported.originalURLsByDisplayUUID)
        }
        if imported.wallpaperEnabled || imported.wallpaperMode != nil || imported.wallpaperFolder != nil {
            wallpaper.update { settings in
                if imported.wallpaperEnabled {
                    settings.mode = WallpaperMode(rawValue: imported.wallpaperMode ?? "") ?? .both
                }
                if let folder = imported.wallpaperFolder { settings.folderPath = folder }
                if let terrain = imported.wallpaperTerrain { settings.terrain = terrain }
                if let mood = imported.wallpaperMood { settings.mood = mood }
                settings.animate = imported.wallpaperAnimate
            }
        }
        AppDefaults.current.set(imported.musicWallpaperEnabled, forKey: MusicWallpaperController.enabledKey)
        if imported.lockScreenEnabled {
            lockScreen.update { settings in
                settings.enabled = true
                if let raw = imported.lockScreenDetail, let detail = LockScreenDetail(rawValue: raw) {
                    settings.detail = detail
                }
            }
        }
    }

    @MainActor
    public func start() {
        _ = try? platform.migrateLegacyWidgetsIfNeeded()
        _ = try? FileManager.default.createDirectory(at: widgetDirectory, withIntermediateDirectories: true)
        // Before the server launches, so its first directory scan already sees the widget.
        installStarterWidgetIfNeeded()
        applyImportedKatiKatiDefaultsIfNeeded()
        wallpaper.start()
        videoWallpaper.start()
        depthWallpaper.start()
        vinylTurntable.start()
        dynamicWallpaper.start()
        overlay.start()
        MainActor.assumeIsolated {
            overlay.setLocationCaption(videoWallpaper.currentTitle)
        }
        lockScreen.start()
        // Calm Desktop is a desktop-wide dim, so it has to be re-applied before any window is
        // created; the coordinator also applies it to windows built later.
        MainActor.assumeIsolated {
            coordinator.setCalmDesktop(MenuBarPreferences.load().calmDesktop)
            coordinator.setWidgetsInteractive(MenuBarPreferences.load().interactiveWidgets)
        }
        sceneWallpaper.shouldMatch = { [weak self] in
            self?.lockScreen.settings.matchesSystemWallpaper ?? false
        }
        lockScreen.onSettingsChange = { [weak self] in
            self?.sceneWallpaper.sync(reason: "lock settings")
        }
        sceneWallpaper.start()
        lockToDesktop.start()
        _ = supervisor.start()
    }

    /// Copies the getting-started widget when the folder is empty.
    ///
    /// A new install otherwise lands on a completely blank desktop: nothing is installed until
    /// the user opens the library and picks something, and a widgets app whose first impression
    /// is "nothing happened" reads as broken. Only the welcome card is copied — which widgets
    /// someone actually wants is theirs to choose.
    public func installStarterWidgetIfNeeded() {
        guard PresetInstaller.entries(in: widgetDirectory).isEmpty else { return }
        do {
            let result = try PresetInstaller.install(
                from: platform.presetsDirectory,
                to: widgetDirectory,
                only: ["GettingStarted.jsx"]
            )
            guard !result.installed.isEmpty else { return }
            NSLog("first launch: installed starter widget %@", result.installed)
            onStatus?("Welcome widget installed")
        } catch {
            NSLog("could not install the starter widget: %@", error.localizedDescription)
        }
    }

    /// Points the widget server at a different folder.
    ///
    /// The directory is a launch argument, so it cannot change under a running server: persist
    /// it, then restart so the new folder is scanned. Widgets in the old folder are left alone —
    /// silently moving or deleting someone's files because they picked a different folder would
    /// be far worse than leaving them where they are.
    public func setWidgetDirectory(_ url: URL) {
        // Resolve before comparing: the panel can hand back `/tmp/x` when the folder the user
        // is already using is `/private/tmp/x`, which is the same folder, not a new one.
        let url = url.canonicalPathURL
        guard url != widgetDirectory.canonicalPathURL else { return }
        widgetDirectory = url
        flags.widgetDirectory = url
        _ = try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        AppDefaults.current.set(url.path, forKey: AppKitPlatform.widgetDirectoryDefaultsKey)
        onStatus?("Widget folder is now \(url.lastPathComponent) — restarting server")
        supervisor.restart()
    }

    @MainActor
    // MARK: Wallpaper controls for the app module

    // The video controller is main-actor isolated; HostApp is not, so each hop goes through
    // `assumeIsolated` at the call site (every caller here is already on the main thread).
    public var wallpaperSceneTitle: String? {
        MainActor.assumeIsolated { videoWallpaper.currentTitle }
    }
    public var wallpaperIsPaused: Bool {
        MainActor.assumeIsolated { videoWallpaper.isPaused }
    }
    public var wallpaperPauseSummary: String? {
        MainActor.assumeIsolated {
            guard videoWallpaper.settings.isEnabled, !videoWallpaper.isPaused else { return nil }
            return videoWallpaper.lastReasons.first?.title
        }
    }
    public var wallpaperPlaybackRate: Double {
        MainActor.assumeIsolated { videoWallpaper.settings.clampedRate }
    }
    public func toggleWallpaperPause() {
        MainActor.assumeIsolated { videoWallpaper.toggleManualPause() }
    }
    public func setWallpaperPaused(_ paused: Bool) {
        MainActor.assumeIsolated { videoWallpaper.setManualPaused(paused) }
    }
    public func nextWallpaperVideo() {
        MainActor.assumeIsolated { videoWallpaper.next() }
    }
    public func previousWallpaperVideo() {
        MainActor.assumeIsolated { videoWallpaper.previous() }
    }
    public func setWallpaperPlaybackRate(_ rate: Double) {
        MainActor.assumeIsolated { videoWallpaper.update { $0.playbackRate = rate } }
    }

    // MARK: Menu bar

    /// The system's current track, for the menu bar's now-playing glance and strip.
    public func nowPlayingTrack(maxAge: TimeInterval = 2) -> NowPlayingRichTrack? {
        mediaProbe.track(maxAge: maxAge)
    }

    /// Listens to MediaRemote's now-playing change notification through the bundled adapter.
    ///
    /// The app entry point calls this once, after the menu bar is installed. Tests must not call
    /// it: they would spawn the media adapter. Until it runs, the cached read plus the menu bar's
    /// 30 s safety tick still report the track, just later.
    public func startNowPlayingEventStream() {
        guard nowPlayingEvents == nil else { return }
        let stream = NowPlayingEventStream()
        stream.start { [weak self] track in
            // One line per change, so a live track change is visible in the log instead of
            // guessed at. MediaRemote sends a few per song, never one a second.
            NSLog("now-playing: change event — %@", track?.snapshot.title ?? "nothing playing")
            self?.mediaProbe.ingest(track)
        }
        nowPlayingEvents = stream
    }

    /// Stops the change stream, so its adapter process does not outlive the app.
    public func stopNowPlayingEventStream() {
        nowPlayingEvents?.stop()
        nowPlayingEvents = nil
    }

    /// Forwards a transport command to whichever player owns the system now-playing session.
    public func sendMediaCommand(_ command: MediaRemoteCommand) {
        mediaProbe.sendCommand(command)
    }

    @MainActor
    public var isCalmDesktop: Bool { coordinator.isCalmDesktop }

    /// Whether widget pages accept clicks, so a widget's own buttons work.
    @MainActor
    public var areWidgetsInteractive: Bool { coordinator.areWidgetsInteractive }

    /// Persists the interaction switch and applies it to every widget window.
    public func setWidgetsInteractive(_ enabled: Bool) {
        var preferences = MenuBarPreferences.load()
        preferences.interactiveWidgets = enabled
        preferences.save()
        NotificationCenter.default.post(name: MenuBarPreferences.didChangeNotification, object: nil)
        MainActor.assumeIsolated { coordinator.setWidgetsInteractive(enabled) }
        NSLog("widgets: interactive %@", enabled ? "on" : "off")
    }

    /// Persists Calm Desktop and applies it to every widget surface.
    public func setCalmDesktop(_ enabled: Bool) {
        var preferences = MenuBarPreferences.load()
        preferences.calmDesktop = enabled
        preferences.save()
        NotificationCenter.default.post(name: MenuBarPreferences.didChangeNotification, object: nil)
        MainActor.assumeIsolated { coordinator.setCalmDesktop(enabled) }
    }

    public enum WallpaperEngineKind: Sendable {
        case still, video, depth, dynamic, vinyl
    }

    @MainActor
    public func deactivateOtherWallpaperEngines(except active: WallpaperEngineKind) {
        if active != .still, wallpaper.settings.mode.isActive {
            wallpaper.setMode(.off)
        }
        if active != .video, videoWallpaper.isEnabled {
            videoWallpaper.setEnabled(false)
        }
        if active != .depth, depthWallpaper.isEnabled {
            depthWallpaper.setEnabled(false)
        }
        if active != .dynamic, dynamicWallpaper.isActive {
            dynamicWallpaper.deactivate(restore: true)
        }
        if active != .vinyl, vinylTurntable.isEnabled {
            vinylTurntable.setEnabled(false)
        }
    }

    /// Installs the widget set a scene preset names.
    ///
    /// A pack is wallpaper + clock + dock + widgets, but only the library owns the importer and
    /// the bundled catalog, so the host asks it rather than growing a second install path. Set by
    /// `WidgetLibraryModel` at launch; a scene applied from the menu bar installs the same widgets
    /// as one applied in the Studio.
    public var installSceneWidgets: (([String]) -> Void)?

    /// Applies a Whole-Mac Scene Preset to the desktop.
    ///
    /// Lives here rather than in the library model so the popover and the Studio perform exactly
    /// the same writes, and so the active preset id is persisted once for both surfaces.
    @MainActor
    public func applyScenePreset(_ preset: WholeMacScenePreset) {
        // The lock facet first: it writes `matchesSystemWallpaper`, which the scene sync reads
        // when the background change below notifies it. It is engine-agnostic.
        if let facet = preset.lock {
            lockScreen.update { $0.apply(facet) }
        }
        switch preset.backgroundEngine {
        case .depth:
            applyDepthScene(preset)
        case .video:
            applyVideoScene(preset)
        case .vinyl:
            applyVinylScene(preset)
        }
        rememberActiveScenePreset(preset.id)
        if !preset.installedWidgetIDs.isEmpty {
            installSceneWidgets?(preset.installedWidgetIDs)
        }
    }

    /// The historical half of a scene: a Depth pack, a phase, the clock and the dock.
    @MainActor
    private func applyDepthScene(_ preset: WholeMacScenePreset) {
        deactivateOtherWallpaperEngines(except: .depth)
        restoreManualVideoPlaylistIfNeeded()
        depthWallpaper.update({ settings in
            settings.activePackID = preset.packId
            settings.phaseOverride = DepthPhaseKind(rawValue: preset.phaseMode)
            settings.scrubberMinutes = preset.minutes
            settings.clockStyle = preset.clock
            settings.companions.musicDockTheme = preset.dockTheme
            if !settings.isEnabled { settings.isEnabled = true }
        }, animated: true)
    }

    /// The video half: the live engine takes the background and the scene's one video replaces
    /// the active playlist. The clock/dock facets are Depth-rendered, so they are not painted.
    @MainActor
    private func applyVideoScene(_ preset: WholeMacScenePreset) {
        guard let facet = preset.video else {
            // A malformed video scene falls back to its depth half rather than a blank desktop.
            applyDepthScene(preset)
            return
        }
        deactivateOtherWallpaperEngines(except: .video)
        if manualVideoRestore == nil {
            manualVideoRestore = videoWallpaper.settings.playlist
        }
        let video = resolvedVideo(for: facet)
        videoWallpaper.update { settings in
            settings.playlist = [video]
            if let rate = facet.playbackRate { settings.playbackRate = rate }
            if let rotation = facet.rotation { settings.rotation = rotation }
            settings.isEnabled = true
        }
    }

    /// The Vinyl half: the turntable surface takes the desktop and the deck's config comes from
    /// the scene. Depth's clock and Music Dock are depth-only, so they are not painted here.
    @MainActor
    private func applyVinylScene(_ preset: WholeMacScenePreset) {
        deactivateOtherWallpaperEngines(except: .vinyl)
        restoreManualVideoPlaylistIfNeeded()
        vinylTurntable.update { settings in
            settings.scene = preset.vinyl ?? VinylSceneConfig()
            settings.isEnabled = true
        }
    }

    /// Puts the user's own playlist back when a scene stops owning the background. The engine
    /// stays off; the library is restored so re-enabling video shows it again.
    @MainActor
    private func restoreManualVideoPlaylistIfNeeded() {
        guard let restore = manualVideoRestore else { return }
        manualVideoRestore = nil
        videoWallpaper.update { $0.playlist = restore }
    }

    /// Prefer a playlist entry with the same catalogue id (it may point at a cached copy), then
    /// rebuild the scene's video from the saved snapshot.
    @MainActor
    private func resolvedVideo(for facet: SceneVideoBackground) -> WallpaperVideo {
        if let match = videoWallpaper.settings.playlist.first(where: { $0.id == facet.videoID }) {
            return match
        }
        return WallpaperVideo(
            id: facet.videoID,
            title: facet.title,
            caption: nil,
            timeOfDay: facet.timeOfDay,
            scene: nil,
            pack: facet.pack,
            url: facet.url,
            source: facet.source,
            duration: nil,
            rotation: facet.rotation ?? 0
        )
    }

    @MainActor
    @discardableResult
    public func applyScenePreset(_ preset: WholeMacScenePreset, to displayUUID: String) -> Bool {
        guard depthWallpaper.settings.arrangement == .independent,
              NSScreen.screens.contains(where: { WallpaperEngine.displayUUID(for: $0) == displayUUID }) else { return false }
        depthWallpaper.update({
            $0.apply(preset, toDisplay: displayUUID)
        }, animated: true)
        return true
    }

    /// Sets the Depth phase on one display, or on every display when `uuid` is nil.
    @MainActor
    public func setDepthPhase(_ phase: DepthPhaseKind?, forDisplayUUID uuid: String?) {
        depthWallpaper.setPhase(phase, forDisplayUUID: uuid)
    }

    /// Drives the live Music module's real drag/resize handlers for a packaged smoke check.
    @MainActor
    public func smokeMusic(by offset: CGSize) -> String {
        depthWallpaper.smokeMusic(by: offset)
    }

    /// Records which preset is active so the Studio tile and the popover agree on the ring.
    public func rememberActiveScenePreset(_ id: String) {
        var preferences = MenuBarPreferences.load()
        preferences.activeScenePresetID = id
        preferences.save()
        NotificationCenter.default.post(name: MenuBarPreferences.didChangeNotification, object: nil)
    }

    public func stop() {
        bridge.stopHeartbeat()
        MainActor.assumeIsolated { lockToDesktop.stop() }
        MainActor.assumeIsolated { sceneWallpaper.stop() }
        lockScreen.stop()
        overlay.stop()
        MainActor.assumeIsolated { depthWallpaper.stop() }
        MainActor.assumeIsolated { vinylTurntable.stop() }
        MainActor.assumeIsolated { dynamicWallpaper.stop() }
        MainActor.assumeIsolated { videoWallpaper.stop() }
        wallpaper.stop()
        stopNowPlayingEventStream()
        pollTimer?.invalidate()
        pollTimer = nil
        socket.close()
        coordinator.shutdown()
        supervisor.stop()
    }

    /// The server reads `--login-shell` at launch, so toggling this restarts it.
    public func setLoginShell(_ enabled: Bool) {
        guard enabled != loginShell else { return }
        loginShell = enabled
        flags.loginShell = enabled
        AppDefaults.current.set(enabled, forKey: "loginShell")
        onStatus?("Login shell \(enabled ? "on" : "off") — restarting server")
        supervisor.restart()
    }

    public func restartServer() {
        supervisor.restart()
    }

    private func serverDidStart(port: Int) {
        self.port = port
        onStatus?("Server running on port \(port)")
        socket.open(url: URL(string: "ws://127.0.0.1:\(port)/")!, authToken: serverAuthToken)
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(
            withTimeInterval: pollInterval,
            repeats: true
        ) { [weak self] _ in
            self?.refreshState(port: port)
        }
        refreshState(port: port)
        onServerStarted?(port)
    }

    private func refreshState(port: Int) {
        // One poll at a time: a slow response must not pile up behind the 1 Hz timer.
        guard !pollInFlight else { return }
        pollInFlight = true
        let url = URL(string: "http://127.0.0.1:\(port)/state/")!
        Task { [weak self] in
            guard let self else { return }
            let fetched = try? await WidgetStateResponse.fetch(from: url)
            await MainActor.run {
                self.pollInFlight = false
                // Drop results for a server that has since stopped or moved to another port,
                // and ones that raced a local settings change (the next poll catches up).
                guard let fetched, self.port == port else { return }
                if Date().timeIntervalSince(self.lastLocalChange) < 1.5 { return }
                self.state = fetched
                self.coordinator.apply(state: fetched, port: port)
                self.onStateChange?(fetched)
            }
        }
    }

    // MARK: - Widget actions

    public var widgetIDs: [String] {
        state.widgets.keys.sorted()
    }

    public func settings(for widgetID: String) -> WidgetSettings {
        state.settings(for: widgetID)
    }

    /// Asks every open widget to re-run its command now.
    public func refreshWidgets(ids: [String]? = nil) {
        let targets = ids ?? widgetIDs
        guard !targets.isEmpty else {
            NSLog("widgets: nothing to refresh")
            onStatus?("No widgets to refresh")
            return
        }
        for id in targets {
            socket.send(["type": "WIDGET_WANTS_REFRESH", "payload": id])
        }
        NSLog("widgets: refreshed %d", targets.count)
        onStatus?("Refreshed \(targets.count) widget(s)")
    }

    public func reloadWidgets() {
        coordinator.reloadAll()
        NSLog("widgets: reloaded")
        onStatus?("Reloaded widgets")
    }

    public func updateSettings(
        _ widgetID: String,
        _ mutate: @escaping (inout WidgetSettings) -> Void
    ) {
        var settings = self.settings(for: widgetID)
        mutate(&settings)
        socket.send([
            "type": "WIDGET_SETTINGS_CHANGED",
            "payload": ["id": widgetID, "settings": settings.dictionary],
        ])
        // Mirror the change locally so `set hidden of widget 1 to true` followed by a read
        // in the same AppleScript event sees the new value; the next poll replaces this with
        // the server's own copy, which is the one that owns the file.
        state.settings[widgetID] = settings
        lastLocalChange = Date()
        onStatus?("Updated \(widgetID)")
    }

    public func setHidden(_ hidden: Bool, for widgetID: String) {
        updateSettings(widgetID) { $0.hidden = hidden }
    }

    // MARK: - Desktop layout

    /// Toggles the per-display Edit Desktop Layout overlay (⌘E).
    @MainActor
    public func toggleLayoutEditing() {
        coordinator.toggleEditingLayout()
    }

    @MainActor
    public var isEditingLayout: Bool { coordinator.isEditingLayout }

    /// Locks or unlocks every native card, so a normal click can never move one by accident.
    @MainActor
    public func toggleLockAllWidgets() {
        coordinator.setAllWidgetsLocked(!coordinator.allWidgetsLocked)
    }

    @MainActor
    public func setWidgetsLocked(_ locked: Bool) {
        coordinator.setAllWidgetsLocked(locked)
    }

    @MainActor
    public func setEditingLayout(_ enabled: Bool) {
        coordinator.setEditingLayout(enabled)
    }

    @MainActor
    public var allWidgetsLocked: Bool { coordinator.allWidgetsLocked }

    // MARK: - Bulk visibility

    /// The widgets that are currently visible (i.e. not hidden).
    public var visibleWidgetIDs: [String] {
        widgetIDs.filter { !settings(for: $0).hidden }
    }

    /// Makes every widget visible now.
    ///
    /// Both bulk actions live here, not in the windows that offer them, so the menu bar,
    /// the library and AppleScript all run the same loop. Each change goes over the socket
    /// as its own `WIDGET_SETTINGS_CHANGED`, and `updateSettings` mirrors it into
    /// `state.settings` as it goes — which is what lets the loop read a consistent `hidden`
    /// value on every iteration.
    public func enableAllVisibleNow() {
        let targets = widgetIDs.filter { settings(for: $0).hidden }
        guard !targets.isEmpty else {
            onStatus?("All widgets are already visible")
            return
        }
        for id in targets {
            setHidden(false, for: id)
        }
        onStatus?("Showing \(targets.count) widget(s)")
    }

    /// Hides every visible widget now.
    public func disableAllNow() {
        let targets = visibleWidgetIDs
        guard !targets.isEmpty else {
            onStatus?("No visible widgets to hide")
            return
        }
        for id in targets {
            setHidden(true, for: id)
        }
        onStatus?("Hid \(targets.count) widget(s)")
    }

    public func installPresets() {
        do {
            let result = try PresetInstaller.install(
                from: platform.presetsDirectory,
                to: widgetDirectory
            )
            let message = result.installed.isEmpty
                ? "Presets already installed (\(result.skipped.count) present)"
                : "Installed \(result.installed.count) preset(s)"
            onStatus?(message)
            NSLog("presets: installed %@, already present %@", result.installed, result.skipped)
        } catch {
            onStatus?("Preset install failed: \(error.localizedDescription)")
        }
    }

    public var widgetDirectoryURL: URL { widgetDirectory }
    public var settingsDirectoryURL: URL { settingsDirectory }

    public func revealWidgetDirectory() {
        try? FileManager.default.createDirectory(at: widgetDirectory, withIntermediateDirectories: true)
        platform.revealInFinder(widgetDirectory)
    }

    public func visitGallery() {
        if let url = URL(string: "https://github.com/felixhageloh/uebersicht-widgets") {
            platform.openExternal(url)
        }
    }
}
