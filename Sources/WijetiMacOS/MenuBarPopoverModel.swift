import AppKit
import Combine
import SwiftUI
import WijetiCore

// MARK: - Status input

/// Builds the plain status value the status item and the popover share, so the two surfaces can
/// never disagree about what is playing.
@MainActor
enum MenuBarStatusBuilder {
    static func engineKind(_ host: HostApp) -> MenuBarEngineKind {
        if host.vinylTurntable.isEnabled { return .vinyl }
        if host.depthWallpaper.isEnabled { return .depth }
        if host.videoWallpaper.isEnabled { return .aerial }
        if host.dynamicWallpaper.isActive { return .dynamic }
        if host.wallpaper.settings.mode.isActive { return .still }
        return .none
    }

    /// The phase on the main display, falling back to the manual override and then to day, so the
    /// icon has an answer even before a pack has resolved.
    static func phase(_ host: HostApp, displayUUID: String? = nil) -> DepthPhaseKind {
        let screen = displayUUID.flatMap { uuid in
            NSScreen.screens.first { WallpaperEngine.displayUUID(for: $0) == uuid }
        } ?? NSScreen.main ?? NSScreen.screens.first
        if let screen,
           let uuid = WallpaperEngine.displayUUID(for: screen),
           let active = host.depthWallpaper.activePhase(forDisplayUUID: uuid) {
            return active.phase
        }
        return host.depthWallpaper.settings.phaseOverride ?? .day
    }

    /// The app covering the desktop, when that is what paused playback. Wijeti itself does not
    /// count: claiming "covered by Wijeti" would be a status line about nothing.
    static func coveringApp() -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return nil }
        return app.localizedName
    }

    static func input(
        host: HostApp,
        mode: MenuBarDisplayMode,
        temperature: Double?,
        fahrenheit: Bool,
        track: NowPlayingRichTrack?
    ) -> MenuBarStatusInput {
        let video = host.videoWallpaper
        return MenuBarStatusInput(
            mode: mode,
            phase: phase(host),
            engine: engineKind(host),
            isPaused: video.isEnabled && video.isPaused,
            pauseReason: video.isEnabled ? video.lastReasons.first : nil,
            coverage: video.isEnabled ? video.conditions.coverage : 0,
            coveringApp: coveringApp(),
            temperatureCelsius: temperature,
            usesFahrenheit: fahrenheit,
            trackTitle: track?.snapshot.title,
            isTrackPlaying: track?.snapshot.isPlaying ?? false,
            isCalm: host.isCalmDesktop
        )
    }
}

// MARK: - Model

/// State behind the menu-bar popover.
///
/// Holds the host weakly (the app owns it for the whole process lifetime, so a strong reference
/// would only make teardown order murkier) and reads every value from the live controllers rather
/// than keeping a second copy of the wallpaper settings.
@MainActor
final class MenuBarPopoverModel: ObservableObject {
    struct ActiveWidgetRow: Identifiable, Equatable {
        let id: String
        let title: String
        let visible: Bool
        let error: String?
    }

    struct DisplayChoice: Identifiable, Equatable {
        let id: String
        let title: String
        let uuid: String?

        static let all = DisplayChoice(id: "all", title: "All displays", uuid: nil)
    }

    @Published private(set) var mode: MenuBarDisplayMode = .adaptive
    @Published private(set) var calm = false
    @Published private(set) var phase: DepthPhaseKind = .day
    @Published private(set) var scenePhaseTitle = "Day"
    @Published private(set) var phaseOverride: DepthPhaseKind?
    @Published private(set) var displays: [DisplayChoice] = [.all]
    @Published private(set) var selectedDisplayID = DisplayChoice.all.id
    @Published private(set) var isPeeking = false
    @Published private(set) var engine: MenuBarEngineKind = .none
    @Published private(set) var sceneTitle = ""
    @Published private(set) var engineDetail = ""
    @Published private(set) var baseImage: NSImage?
    @Published private(set) var maskImage: NSImage?
    @Published private(set) var videoEnabled = false
    @Published private(set) var videoPaused = false
    @Published private(set) var overriding = false
    /// True when a guard — not the user — is holding playback.
    @Published private(set) var isGuarded = false
    @Published private(set) var pauseReason: PauseReason?
    @Published private(set) var isPlaying = false
    @Published private(set) var guardLine = ""
    @Published private(set) var presets: [WholeMacScenePreset] = []
    @Published private(set) var activeSceneID = MenuBarPreferences.defaultScenePresetID
    @Published private(set) var track: NowPlayingRichTrack?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var isEditingLayout = false
    @Published private(set) var musicDockVisible = false
    @Published private(set) var vinylEnabled = false
    @Published private(set) var vinylVariant: VinylSceneVariant = .afterHours
    @Published private(set) var lockPreviewActive = false
    @Published private(set) var activeWidgets: [ActiveWidgetRow] = []

    var onRequestClose: (() -> Void)?
    var onOpenStudio: (() -> Void)?
    var onOpenPreferences: (() -> Void)?
    var onOpenAddWidget: (() -> Void)?
    var onOpenWidgetsLibrary: (() -> Void)?
    var onQuit: (() -> Void)?
    private weak var host: HostApp?
    private let store: WholeMacScenePresetStore
    private var timer: Timer?
    private var lockPreviewTimer: Timer?
    private var peekTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(host: HostApp) {
        self.host = host
        store = WholeMacScenePresetStore(
            url: host.settingsDirectoryURL.appendingPathComponent(WholeMacScenePresetStore.fileName)
        )
        presets = store.allPresets()
    }

    // MARK: Lifecycle

    func start() {
        guard timer == nil else {
            refresh()
            return
        }
        installObservers()
        refresh()
        let timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = 0.4
        self.timer = timer
    }

    /// Called when the popover closes. Timers stop so a closed popover costs nothing; a running
    /// 15-second lock-screen preview is left alone, because it is the user's own action.
    func stop() {
        timer?.invalidate()
        timer = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        for name in [
            DepthWallpaperController.didChangeNotification,
            VideoWallpaperController.didChangeNotification,
        ] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
    }

    // MARK: Reading state

    func refresh() {
        guard let host else { return }
        let preferences = MenuBarPreferences.load()
        mode = preferences.mode
        calm = preferences.calmDesktop
        activeSceneID = preferences.activeScenePresetID
        presets = store.allPresets()
        vinylEnabled = host.vinylTurntable.isEnabled
        vinylVariant = host.vinylTurntable.settings.scene.variant

        let depth = host.depthWallpaper
        let video = host.videoWallpaper
        engine = MenuBarStatusBuilder.engineKind(host)
        refreshDisplays()
        phase = MenuBarStatusBuilder.phase(host, displayUUID: selectedDisplay.uuid)
        phaseOverride = depth.settings.phaseOverride
        engineDetail = engine.title

        videoEnabled = video.isEnabled
        videoPaused = video.isPaused
        overriding = video.isOverriding
        isGuarded = video.isEnabled && !video.isPaused && !video.lastReasons.isEmpty
        pauseReason = video.isEnabled ? video.lastReasons.first : nil
        if host.vinylTurntable.isEnabled {
            isPlaying = host.vinylTurntable.currentTrack?.snapshot.isPlaying ?? false
        } else {
            isPlaying = video.isEnabled ? !video.isPaused && !video.playbackPaused : depth.isEnabled
        }
        isEditingLayout = host.isEditingLayout
        isPeeking = host.coordinator.isPeeking
        musicDockVisible = depth.settings.companions.showMusicDock
        activeWidgets = host.widgetIDs.map { id in
            let descriptor = host.state.widgets[id]
            let visible = !host.settings(for: id).hidden
            return ActiveWidgetRow(
                id: id,
                title: WidgetTitleFormatter.displayTitle(id: id, filePath: descriptor?.filePath),
                visible: visible,
                error: descriptor?.error
            )
        }
        .sorted { ($0.visible ? 0 : 1, $0.title.lowercased()) < ($1.visible ? 0 : 1, $1.title.lowercased()) }

        let selectedPhase = selectedDisplay.uuid.flatMap { uuid in
            depth.activePhase(forDisplayUUID: uuid)
        }
        if let selectedPhase {
            phase = selectedPhase.phase
        }
        scenePhaseTitle = phase.title
        switch engine {
        case .depth:
            if let uuid = selectedDisplay.uuid,
               let preset = depth.settings.preset(forDisplayUUID: uuid),
               let kind = DepthPhaseKind(rawValue: preset.phaseMode) {
                sceneTitle = preset.name
                scenePhaseTitle = kind.title
            } else {
                let packID = selectedDisplay.uuid.map {
                    depth.settings.packID(forDisplayUUID: $0)
                } ?? depth.settings.activePackID
                sceneTitle = depth.pack(forID: packID)?.name ?? "Wijeti Scene"
                // Keep the badge on the scene the user picked, not on the clock: a Window
                // Horizon (Sunset) preset must read Sunset even at midday.
                if let preset = presets.first(where: { $0.id == activeSceneID }),
                   let kind = DepthPhaseKind(rawValue: preset.phaseMode) {
                    scenePhaseTitle = kind.title
                }
            }
        case .still:
            sceneTitle = "Desktop picture"
        case .aerial:
            sceneTitle = video.currentTitle ?? "Live wallpaper"
        case .vinyl:
            sceneTitle = "Vinyl · \(host.vinylTurntable.settings.scene.variant.title)"
        case .dynamic:
            sceneTitle = host.dynamicWallpaper.activePack?.name ?? "Dynamic scene"
        case .none:
            sceneTitle = "No wallpaper"
        }

        let screen = selectedDisplay.uuid.flatMap { uuid in
            NSScreen.screens.first { WallpaperEngine.displayUUID(for: $0) == uuid }
        } ?? NSScreen.main ?? NSScreen.screens.first
        let activePhase = screen.flatMap { screen in
            WallpaperEngine.displayUUID(for: screen).flatMap { depth.activePhase(forDisplayUUID: $0) }
        }
        baseImage = activePhase
            .flatMap { depth.resolveAssetURL($0.baseUrl) }
            .flatMap(NSImage.init(contentsOf:))
        maskImage = activePhase?.foregroundMaskUrl
            .flatMap { depth.resolveAssetURL($0) }
            .flatMap(NSImage.init(contentsOf:))

        // The popover is only alive while it is open; 8 s keeps a closed popover free and still
        // picks up a track change without spawning the adapter every tick.
        let latestTrack = host.nowPlayingTrack(maxAge: 8)
        track = latestTrack
        artwork = latestTrack?.artworkData.flatMap(NSImage.init(data:))

        guardLine = MenuBarStatusFormatter.guardLine(
            MenuBarStatusBuilder.input(
                host: host,
                mode: mode,
                temperature: nil,
                fahrenheit: false,
                track: latestTrack
            )
        )
    }

    // MARK: Transport

    func togglePlayback() {
        guard let host else { return }
        if host.videoWallpaper.isEnabled {
            host.toggleWallpaperPause()
        } else if host.depthWallpaper.isEnabled {
            host.depthWallpaper.setEnabled(false)
        } else {
            host.deactivateOtherWallpaperEngines(except: .depth)
            host.depthWallpaper.setEnabled(true)
        }
        refresh()
    }

    func nextScene() {
        guard let host else { return }
        if host.videoWallpaper.isEnabled, host.videoWallpaper.playlistCount > 1 {
            host.nextWallpaperVideo()
        } else {
            let phases = DepthPhaseKind.allCases
            let index = phases.firstIndex(of: phase) ?? 0
            setPhase(phases[(index + 1) % phases.count])
        }
        refresh()
    }

    /// "Play Anyway": lets the video engine ignore its guards for this session.
    func playAnyway() {
        host?.videoWallpaper.overrideGuards()
        refresh()
    }

    /// `nil` returns the selected display to following the sun.
    func setPhase(_ phase: DepthPhaseKind?) {
        host?.setDepthPhase(phase, forDisplayUUID: selectedDisplay.uuid)
        refresh()
    }

    // MARK: Displays

    var selectedDisplay: DisplayChoice {
        displays.first { $0.id == selectedDisplayID } ?? .all
    }

    func selectDisplay(_ id: String) {
        guard displays.contains(where: { $0.id == id }) else { return }
        selectedDisplayID = id
        refresh()
    }

    private func refreshDisplays() {
        var choices: [DisplayChoice] = [
            DisplayChoice(id: "all", title: WijetiL10n.localized(.menuBarAllDisplays), uuid: nil)
        ]
        for (index, screen) in NSScreen.screens.enumerated() {
            guard let uuid = WallpaperEngine.displayUUID(for: screen) else { continue }
            let name = screen.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
            choices.append(DisplayChoice(
                id: uuid,
                title: name.isEmpty ? "Display \(index + 1)" : name,
                uuid: uuid
            ))
        }
        displays = choices
        if !choices.contains(where: { $0.id == selectedDisplayID }) {
            selectedDisplayID = DisplayChoice.all.id
        }
    }

    // MARK: Scenes

    func applyScene(_ preset: WholeMacScenePreset) {
        guard let host else { return }
        if let uuid = selectedDisplay.uuid, host.applyScenePreset(preset, to: uuid) {
            // The display-level call keeps the other monitors on their own scenes.
        } else {
            host.applyScenePreset(preset)
        }
        refresh()
    }

    /// One click from the menu bar: take the desktop and show the chosen room.
    func setVinylVariant(_ variant: VinylSceneVariant) {
        guard let host else { return }
        host.deactivateOtherWallpaperEngines(except: .vinyl)
        host.vinylTurntable.update { settings in
            settings.scene.variant = variant
            settings.isEnabled = true
        }
        refresh()
    }

    // MARK: Quick actions

    func toggleCalm() {
        host?.setCalmDesktop(!calm)
        refresh()
    }

    func toggleLayoutEditing() {
        close()
        host?.toggleLayoutEditing()
        refresh()
    }

    func toggleWidgetVisibility(_ id: String) {
        guard let host else { return }
        let currentlyHidden = host.settings(for: id).hidden
        host.setHidden(!currentlyHidden, for: id)
        refresh()
    }

    func refreshWidgets() {
        host?.refreshWidgets()
        refresh()
    }

    /// Re-runs one widget's command without touching the rest of the desktop.
    func refreshWidget(_ id: String) {
        host?.refreshWidgets(ids: [id])
        refresh()
    }

    func autoArrangeWidgets() {
        host?.coordinator.autoArrange()
    }

    /// Raises the desktop for a short look, then lowers it again even if the click is lost.
    func togglePeek() {
        guard let coordinator = host?.coordinator else { return }
        peekTimer?.invalidate()
        peekTimer = nil
        if coordinator.isPeeking {
            coordinator.endPeek()
            isPeeking = false
            return
        }
        coordinator.beginPeek()
        isPeeking = true
        let timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.host?.coordinator.endPeek()
                self.isPeeking = false
                self.peekTimer = nil
            }
        }
        peekTimer = timer
    }

    func openAddWidget() {
        close()
        onOpenAddWidget?()
    }

    func openWidgetsLibrary() {
        close()
        onOpenWidgetsLibrary?()
    }

    func toggleMusicDock() {
        host?.depthWallpaper.update({ settings in
            settings.companions.showMusicDock.toggle()
        })
        refresh()
    }

    func toggleLockScreenPreview() {
        guard let host else { return }
        lockPreviewTimer?.invalidate()
        lockPreviewTimer = nil
        if lockPreviewActive {
            host.lockScreen.endPreview()
            lockPreviewActive = false
            return
        }
        host.lockScreen.previewForLiveCheck()
        lockPreviewActive = true
        let timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.host?.lockScreen.endPreview()
                self.lockPreviewActive = false
                self.lockPreviewTimer = nil
            }
        }
        lockPreviewTimer = timer
    }

    // MARK: Media

    func sendMediaCommand(_ command: MediaRemoteCommand) {
        host?.sendMediaCommand(command)
        // The probe refreshes asynchronously; pick the new state up on the next tick.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.refresh()
        }
    }

    func close() { onRequestClose?() }
    func openStudio() { onOpenStudio?() }
    func openPreferences() { onOpenPreferences?() }
    func quit() { onQuit?() }
}
