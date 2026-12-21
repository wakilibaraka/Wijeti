import ImageIO
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WijetiCore

// MARK: - Model

@MainActor
final class DesktopVideoTelemetry: ObservableObject {
    @Published var videoCount = 0
    @Published var videoStatus = ""
    @Published var videoPaused = false
    @Published var pauseReasons: [PauseReason] = []
    @Published var videoCoverage: Double = 0
    @Published var isOverriding = false
}

/// State behind the desktop picture, which lives in the Widget Library's main window.
///
/// Two engines share this page: the still scenes (`WallpaperEngine`, painted through
/// `NSWorkspace`) and the live video wallpaper (`VideoWallpaperController`, drawn on its own
/// desktop-level windows). They are mutually exclusive — turning one on turns the other off —
/// because both want the same pixels.
@MainActor
final class DesktopPictureModel: ObservableObject {
    @Published private(set) var mode: WallpaperMode
    @Published private(set) var folder: String
    @Published private(set) var terrain: WallpaperTerrain = .auto
    /// The folder name, the picture the mode resolves to, and the phase driving it — read from
    /// the engine, so the pane never claims a picture the engine would not paint.
    @Published private(set) var summary: String
    /// Non-empty when a wallpaper restore could not complete or used the system fallback.
    @Published private(set) var restoreMessage = ""
    @Published private(set) var lockScreenEnabled: Bool
    @Published private(set) var lockScreenDetail: LockScreenDetail
    /// The cards the lock surface draws, in `LockScreenWidget.defaultCards` order.
    @Published private(set) var lockScreenWidgets: [LockScreenWidget] = LockScreenWidget.defaultCards

    // Live video
    @Published private(set) var video: DesktopVideoSettings
    @Published private(set) var videoMessage = ""
    let videoTelemetry = DesktopVideoTelemetry()

    var videoCount: Int { videoTelemetry.videoCount }
    var videoStatus: String { videoTelemetry.videoStatus }
    var videoPaused: Bool { videoTelemetry.videoPaused }
    var pauseReasons: [PauseReason] { videoTelemetry.pauseReasons }
    var videoCoverage: Double { videoTelemetry.videoCoverage }
    var isOverriding: Bool { videoTelemetry.isOverriding }

    // Live HUD overlay
    @Published private(set) var overlay: OverlayLayout

    // 4-Layer Depth Scenes
    @Published private(set) var depth: DepthWallpaperSettings
    @Published private(set) var depthPacks: [DepthScenePack] = []
    @Published private(set) var depthMessage = ""
    @Published private(set) var depthBusy = false

    // Vinyl turntable
    @Published private(set) var vinyl: VinylSettings
    @Published private(set) var vinylTrack: NowPlayingRichTrack?
    @Published private(set) var vinylArtwork: NSImage?
    @Published private(set) var vinylSampledAt = Date()
    /// Why the deck is frozen right now (empty when it may move), and how covered the busiest
    /// display is, so the Vinyl panel can say what the guards are doing.
    @Published private(set) var vinylPauseReasons: [PauseReason] = []
    @Published private(set) var vinylCoverage: Double = 0

    // Aerial catalogue, cache and feeds
    @Published var catalogFilter = AerialCatalogFilter()
    @Published private(set) var cacheBytes: Int64 = 0
    @Published private(set) var caching: Set<String> = []
    @Published private(set) var cacheProgress: [String: Double] = [:]
    @Published private(set) var feedMessage = ""

    // macOS system wallpaper bitmap cache
    @Published private(set) var systemCacheBytes: Int64 = 0
    @Published private(set) var systemCacheFileCount = 0
    @Published private(set) var systemCacheReclaimableBytes: Int64 = 0
    @Published private(set) var systemCacheMessage = ""
    @Published private(set) var isClearingSystemCache = false

    private let host: HostApp
    private var wallpaperObserver: NSObjectProtocol?
    private var videoObserver: NSObjectProtocol?
    private var overlayObserver: NSObjectProtocol?
    private var depthObserver: NSObjectProtocol?
    private var vinylObserver: NSObjectProtocol?

    init(host: HostApp) {
        self.host = host
        mode = host.wallpaper.settings.mode
        folder = host.wallpaper.settings.folderPath ?? ""
        summary = ""
        lockScreenEnabled = host.lockScreen.settings.enabled
        lockScreenDetail = host.lockScreen.settings.detail
        lockScreenWidgets = host.lockScreen.settings.widgets
        video = host.videoWallpaper.settings
        overlay = host.overlay.layout
        depth = host.depthWallpaper.settings
        depthPacks = host.depthWallpaper.allPacks
        vinyl = host.vinylTurntable.settings
        vinylTrack = host.vinylTurntable.currentTrack
        vinylArtwork = host.vinylTurntable.artwork
        vinylSampledAt = host.vinylTurntable.sampledAt
        vinylPauseReasons = host.vinylTurntable.pauseReasons
        vinylCoverage = host.vinylTurntable.coverage
        refresh()
        refreshVideo()
        refreshCache()
        wallpaperObserver = NotificationCenter.default.addObserver(
            forName: WallpaperEngine.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        videoObserver = NotificationCenter.default.addObserver(
            forName: VideoWallpaperController.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshVideo() }
        }
        overlayObserver = NotificationCenter.default.addObserver(
            forName: OverlayController.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.overlay = self?.host.overlay.layout ?? OverlayLayout() }
        }
        depthObserver = NotificationCenter.default.addObserver(
            forName: DepthWallpaperController.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshDepth() }
        }
        vinylObserver = NotificationCenter.default.addObserver(
            forName: VinylTurntableController.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshVinyl() }
        }
    }

    deinit {
        if let wallpaperObserver { NotificationCenter.default.removeObserver(wallpaperObserver) }
        if let videoObserver { NotificationCenter.default.removeObserver(videoObserver) }
        if let overlayObserver { NotificationCenter.default.removeObserver(overlayObserver) }
        if let depthObserver { NotificationCenter.default.removeObserver(depthObserver) }
        if let vinylObserver { NotificationCenter.default.removeObserver(vinylObserver) }
    }

    // MARK: Still scenes

    func setMode(_ mode: WallpaperMode) {
        if mode.isActive && self.mode == .off {
            let alert = NSAlert()
            alert.messageText = "Apply wallpaper to these displays?"
            alert.informativeText = host.wallpaper.previewAssignments(for: mode)
            alert.addButton(withTitle: "Apply Wallpaper")
            alert.addButton(withTitle: "Cancel")
            // NSAlert does not bind Escape to Cancel for an accessory app; bind both keys explicitly.
            alert.buttons.first?.keyEquivalent = "\r"
            alert.buttons.last?.keyEquivalent = "\u{1b}"
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        if mode.isActive {
            host.deactivateOtherWallpaperEngines(except: .still)
        }
        host.wallpaper.setMode(mode)
        refresh()
        refreshVideo()
        refreshDepth()
    }

    func setTerrain(_ terrain: WallpaperTerrain) {
        host.wallpaper.update { $0.terrain = terrain.rawValue }
        refresh()
    }

    /// Asks for a folder of pictures. Cancelling keeps whatever was configured.
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Review Folder"
        panel.message = "Choose a folder of pictures. Wijeti looks for dawn.jpg, day.jpg, golden.jpg, dusk.jpg, night.jpg and default.jpg."
        if let current = host.wallpaper.settings.folderURL {
            panel.directoryURL = current
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        let pictures = files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { file -> String? in
            guard file.pathExtension.lowercased() == "jpg",
                  let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                  let width = properties[kCGImagePropertyPixelWidth as String],
                  let height = properties[kCGImagePropertyPixelHeight as String] else { return nil }
            return "\(file.lastPathComponent) · \(width) × \(height)"
        }
        let alert = NSAlert()
        alert.messageText = pictures.isEmpty ? "No JPEG wallpapers found" : "Use this wallpaper folder?"
        if pictures.isEmpty {
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }
        alert.informativeText = "Choose pictures you have permission to use. Check that the images are free of embedded clocks and widgets.\n\n"
            + pictures.prefix(12).joined(separator: "\n")
        alert.addButton(withTitle: "Use Folder")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.keyEquivalent = "\r"
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        host.wallpaper.setFolder(url)
        refresh()
    }

    func clearFolder() {
        host.wallpaper.setFolder(nil)
        refresh()
    }

    func revealFolder() {
        guard let folder = host.wallpaper.settings.folderURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    func setLockScreenEnabled(_ enabled: Bool) {
        host.lockScreen.update { $0.enabled = enabled }
        refresh()
    }

    func setLockScreenDetail(_ detail: LockScreenDetail) {
        host.lockScreen.update { $0.detail = detail }
        refresh()
    }

    /// Adds or removes one card. A newly ticked card joins the end of the stack, so the user's
    /// order from the studio is never reshuffled by ticking a box.
    func setLockScreenWidget(_ widget: LockScreenWidget, enabled: Bool) {
        host.lockScreen.update { settings in
            if enabled {
                if !settings.widgets.contains(widget) { settings.widgets.append(widget) }
            } else {
                settings.widgets.removeAll { $0 == widget }
            }
        }
        refresh()
    }

    /// The studio, where the cards and their placement are designed against a live preview.
    func openLockScreenStudio() {
        host.lockScreenStudio.show()
    }

    func refresh() {
        refreshSystemCacheStats()
        let settings = host.wallpaper.settings
        mode = settings.mode
        folder = settings.folderPath ?? ""
        terrain = WallpaperTerrain(rawValue: settings.terrain ?? "") ?? .auto
        restoreMessage = host.wallpaper.lastRestoreMessage ?? ""
        lockScreenEnabled = host.lockScreen.settings.enabled
        lockScreenDetail = host.lockScreen.settings.detail
        lockScreenWidgets = host.lockScreen.settings.widgets
        guard settings.mode.isActive else {
            summary = "Off — your desktop picture is untouched."
            return
        }
        guard settings.folderURL != nil else {
            summary = host.wallpaper.previewAssignments(for: settings.mode)
            return
        }
        let pictures = host.wallpaper.packPictures.count
        guard let picture = host.wallpaper.resolvedPictureName else {
            summary = "\(pictures) picture(s) here, none for \(host.wallpaper.currentPhase.rawValue) yet."
            return
        }
        summary = "\(host.wallpaper.currentPhase.rawValue.capitalized) · \(picture) · \(pictures) picture(s) in the folder"
    }

    // MARK: Live video

    func refreshVideo() {
        let controller = host.videoWallpaper
        let nextSettings = controller.settings
        if video != nextSettings { video = nextSettings }

        let nextCount = controller.playlistCount
        let nextPaused = controller.playbackPaused
        let nextReasons = controller.lastReasons
        let nextCoverage = controller.conditions.coverage
        let nextOverriding = controller.isOverriding

        let nextStatus: String
        if !nextSettings.isEnabled {
            nextStatus = "Off — your desktop picture is untouched."
        } else if nextCount == 0 {
            nextStatus = "No videos yet. Choose a folder or import an Aerial catalogue."
        } else {
            let title = controller.currentTitle ?? "—"
            var parts = ["\(nextCount) video(s)", nextSettings.arrangement.title, title]
            if nextPaused {
                let reasons = nextReasons.map(\.title).joined(separator: ", ")
                parts.append(nextOverriding ? "paused" : "paused: \(reasons.isEmpty ? "manual" : reasons)")
            } else {
                parts.append(String(format: "%.2f×", nextSettings.clampedRate))
            }
            nextStatus = parts.joined(separator: " · ")
        }

        if videoTelemetry.videoCount != nextCount { videoTelemetry.videoCount = nextCount }
        if videoTelemetry.videoPaused != nextPaused { videoTelemetry.videoPaused = nextPaused }
        if videoTelemetry.pauseReasons != nextReasons { videoTelemetry.pauseReasons = nextReasons }
        if videoTelemetry.videoCoverage != nextCoverage { videoTelemetry.videoCoverage = nextCoverage }
        if videoTelemetry.isOverriding != nextOverriding { videoTelemetry.isOverriding = nextOverriding }
        if videoTelemetry.videoStatus != nextStatus { videoTelemetry.videoStatus = nextStatus }
    }

    // MARK: HUD overlay

    func setOverlayEnabled(_ enabled: Bool) {
        host.overlay.setEnabled(enabled)
        overlay = host.overlay.layout
    }

    func updateOverlay(_ mutate: (inout OverlayLayout) -> Void) {
        host.overlay.update(mutate)
        overlay = host.overlay.layout
    }

    func addOverlayModule(_ kind: OverlayModuleKind) {
        let taken = Set(overlay.modules.map(\.zone))
        let zone = OverlayZone.allCases.first { !taken.contains($0) } ?? .center
        updateOverlay { $0.modules.append(OverlayModule(kind: kind, zone: zone)) }
    }

    func removeOverlayModule(_ id: String) {
        updateOverlay { $0.modules.removeAll { $0.id == id } }
    }

    func moveOverlayModule(_ id: String, to zone: OverlayZone) {
        updateOverlay { $0.move(id, to: zone) }
    }

    func updateOverlayModule(_ id: String, _ mutate: (inout OverlayModule) -> Void) {
        updateOverlay { layout in
            guard let index = layout.modules.firstIndex(where: { $0.id == id }) else { return }
            mutate(&layout.modules[index])
        }
    }

    func setVideoEnabled(_ enabled: Bool) {
        if enabled {
            // One engine at a time: still picture, depth scenes, dynamic packs, and video all own the desktop.
            host.deactivateOtherWallpaperEngines(except: .video)
            refresh()
            refreshDepth()
        }
        host.videoWallpaper.setEnabled(enabled)
        refreshVideo()
    }

    // MARK: 4-Layer Depth Scenes

    func refreshDepth() {
        depth = host.depthWallpaper.settings
        depthPacks = host.depthWallpaper.allPacks
    }

    func setDepthEnabled(_ enabled: Bool) {
        if enabled {
            host.deactivateOtherWallpaperEngines(except: .depth)
            refresh()
            refreshVideo()
        }
        host.depthWallpaper.setEnabled(enabled)
        refreshDepth()
    }

    func updateDepth(_ mutate: (inout DepthWallpaperSettings) -> Void, animated: Bool = false) {
        host.depthWallpaper.update(mutate, animated: animated)
        refreshDepth()
    }

    func setDepthPack(_ packID: String) {
        updateDepth({ $0.activePackID = packID }, animated: true)
    }

    /// Clears saved positions and sizes for the six scene modules on every display.
    func resetDepthModuleLayout() {
        host.depthWallpaper.resetModuleLayout()
        refreshDepth()
    }

    /// Resolved scene module frames for the Home/live preview. Uses the display's saved module
    /// geometry (and collision-free defaults for anything unsaved) rather than a separate preview
    /// layout, so moving or resizing a module is reflected here exactly as on the desktop.
    func depthModuleFrames(for logicalSize: CGSize, displayID: String?) -> [DepthModuleKind: CGRect] {
        if let displayID, let frames = host.depthWallpaper.displayModuleFrames(forDisplayUUID: displayID) {
            return frames
        }
        return DepthModuleLayout.defaultFrames(
            canvas: NativeWidgetSize(width: max(1, logicalSize.width), height: max(1, logicalSize.height)),
            clockStyle: depth.clockStyle
        )
    }

    // MARK: Vinyl turntable

    func refreshVinyl() {
        vinyl = host.vinylTurntable.settings
        vinylTrack = host.vinylTurntable.currentTrack
        vinylArtwork = host.vinylTurntable.artwork
        vinylSampledAt = host.vinylTurntable.sampledAt
        vinylPauseReasons = host.vinylTurntable.pauseReasons
        vinylCoverage = host.vinylTurntable.coverage
    }

    func setVinylEnabled(_ enabled: Bool) {
        if enabled {
            host.deactivateOtherWallpaperEngines(except: .vinyl)
            refresh()
            refreshVideo()
        }
        host.vinylTurntable.setEnabled(enabled)
        refreshVinyl()
    }

    func updateVinyl(_ mutate: (inout VinylSettings) -> Void) {
        host.vinylTurntable.update(mutate)
        refreshVinyl()
    }

    func applyVinyl(variant: VinylSceneVariant) {
        host.deactivateOtherWallpaperEngines(except: .vinyl)
        host.vinylTurntable.update { settings in
            settings.scene.variant = variant
            settings.isEnabled = true
        }
        refreshVinyl()
    }

    func activeDepthPack() -> DepthScenePack? {
        host.depthWallpaper.pack(forID: depth.activePackID)
    }

    func activeDepthPhase() -> DepthScenePhase? {
        activeDepthPack()?.resolvedPhase(
            at: Date(),
            overridePhase: depth.phaseOverride,
            overrideMinutes: depth.scrubberMinutes,
            latitude: depth.latitude,
            longitude: depth.longitude
        )
    }

    func resolveDepthAssetURL(_ raw: String) -> URL? {
        host.depthWallpaper.resolveAssetURL(raw)
    }

    /// The phase this display is showing, honouring its own scene assignment.
    ///
    /// `activeDepthPhase()` answers for the active scene, which is right everywhere except the
    /// Independent arrangement — the one place a display can disagree with the rest.
    func depthPhase(forDisplayUUID uuid: String) -> DepthScenePhase? {
        host.depthWallpaper.activePhase(forDisplayUUID: uuid)
    }

    func depthImage(forDisplayUUID uuid: String) -> NSImage? {
        depthPhase(forDisplayUUID: uuid)
            .flatMap { resolveDepthAssetURL($0.baseUrl) }
            .flatMap(NSImage.init(contentsOf:))
    }

    var connectedDisplays: [(uuid: String, name: String)] {
        NSScreen.screens.enumerated().compactMap { idx, screen in
            guard let uuid = WallpaperEngine.displayUUID(for: screen) else { return nil }
            return (uuid: uuid, name: "Display \(idx + 1): \(screen.localizedName)")
        }
    }

    func setDisplaySceneAssignment(displayUUID: String, packID: String?) {
        updateDepth({ settings in
            if let packID {
                settings.displaySceneAssignments[displayUUID] = packID
            } else {
                settings.displaySceneAssignments.removeValue(forKey: displayUUID)
                settings.clearPreset(forDisplay: displayUUID)
            }
        }, animated: true)
    }

    func importCustomDepthPhoto() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "Add Depth Photo"
        panel.message = "Choose a photo. Wijeti uses Apple Vision to cut out the foreground subject automatically."
        guard panel.runModal() == .OK, let url = panel.url else { return }

        depthBusy = true
        depthMessage = "Generating foreground depth mask…"
        host.depthWallpaper.importCustomSinglePhoto(from: url) { [weak self] result in
            guard let self else { return }
            self.depthBusy = false
            switch result {
            case .success(let pack):
                self.refreshDepth()
                self.depthMessage = "Added “\(pack.name)” with automatic foreground mask."
            case .failure(let error):
                self.depthMessage = error.localizedDescription
            }
        }
    }

    func importCustomDepthFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Import Scene Folder"
        panel.message = "Choose a folder with sunrise/day/sunset/night photos (and optional *-mask.png cutouts)."
        guard panel.runModal() == .OK, let url = panel.url else { return }

        depthBusy = true
        depthMessage = "Segmenting multi-phase scene…"
        host.depthWallpaper.importCustomPhaseFolder(from: url) { [weak self] result in
            guard let self else { return }
            self.depthBusy = false
            switch result {
            case .success(let pack):
                self.refreshDepth()
                self.depthMessage = "Imported “\(pack.name)” (\(pack.phases.count) phase(s))."
            case .failure(let error):
                self.depthMessage = error.localizedDescription
            }
        }
    }

    func setCustomMaskOverride() {
        let activeID = depth.activePackID
        guard depth.customPacks.contains(where: { $0.id == activeID }) else {
            depthMessage = "Select a custom photo or custom pack first to override its mask."
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png]
        panel.prompt = "Use Mask PNG"
        panel.message = "Choose a transparent-sky PNG cutout matching your photo."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try host.depthWallpaper.applyManualMask(from: url, toCustomPackID: activeID)
            refreshDepth()
            depthMessage = "Applied custom mask \(url.lastPathComponent)."
        } catch {
            depthMessage = error.localizedDescription
        }
    }

    func deleteActiveCustomPack() {
        let activeID = depth.activePackID
        guard depth.customPacks.contains(where: { $0.id == activeID }) else { return }
        host.depthWallpaper.deleteCustomPack(id: activeID)
        refreshDepth()
        depthMessage = "Removed custom scene."
    }

    func updateVideo(_ mutate: (inout DesktopVideoSettings) -> Void) {
        host.videoWallpaper.update(mutate)
        refreshVideo()
    }

    func updateGuards(_ mutate: (inout PlaybackGuards) -> Void) {
        host.videoWallpaper.update { mutate(&$0.guards) }
        refreshVideo()
    }

    func chooseVideosFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        panel.message = "Choose a folder of .mp4 or .mov files. Wijeti picks up new files without an import step."
        if let path = video.videosFolder, !path.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        updateVideo { $0.videosFolder = url.path }
    }

    func clearVideosFolder() {
        updateVideo { $0.videosFolder = nil }
    }

    /// Reads an Aerial / AerialCommunity manifest (an `assets` array or a flat list) and makes
    /// its videos the playlist. 240 fps renditions are preferred so slowed playback stays
    /// smooth, and a bad entry is skipped instead of hiding the whole pack.
    func importCatalogue() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        panel.message = "Choose an Aerial catalogue (videos.json or a community entries.json)."
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let videos = try AerialCatalog.parse(data: Data(contentsOf: url))
            guard !videos.isEmpty else {
                videoMessage = "That catalogue has no playable videos."
                return
            }
            let pack = url.deletingPathExtension().lastPathComponent
            let tagged = videos.map { video -> WallpaperVideo in
                var copy = video
                copy.pack = pack
                return copy
            }
            updateVideo { settings in
                // Packs add to each other instead of replacing the previous one, which is what
                // makes the catalogue's Expansion Pack filter useful.
                let known = Set(settings.playlist.map(\.url))
                settings.playlist += tagged.filter { !known.contains($0.url) }
                settings.cataloguePath = url.path
            }
            videoMessage = "Imported \(videos.count) scene(s) from \(pack)."
        } catch {
            videoMessage = error.localizedDescription
        }
    }

    func clearCatalogue() {
        updateVideo { settings in
            settings.playlist = []
            settings.cataloguePath = nil
        }
        catalogFilter = AerialCatalogFilter()
        videoMessage = ""
    }

    // MARK: Catalogue filters

    var catalogueVideos: [WallpaperVideo] {
        video.playlist.filter { $0.source == .aerial }
    }

    var filteredCatalogue: [WallpaperVideo] {
        catalogFilter.apply(to: catalogueVideos, isCached: isCached)
    }

    var catalogueScenes: [String] { AerialCatalogFilter.scenes(in: catalogueVideos) }
    var cataloguePacks: [String] { AerialCatalogFilter.packs(in: catalogueVideos) }
    var cataloguePhases: [WallpaperPhase] { AerialCatalogFilter.phases(in: catalogueVideos) }

    func isCached(_ video: WallpaperVideo) -> Bool {
        host.videoCache.isCached(video.url)
    }

    func play(_ video: WallpaperVideo) {
        updateVideo { settings in
            settings.playlist.removeAll { $0.url == video.url }
            settings.playlist.insert(video, at: 0)
        }
        setVideoEnabled(true)
        videoMessage = "Playing \(video.title)."
    }

    // MARK: Cache

    func refreshCache() {
        cacheBytes = host.videoCache.cachedBytes()
    }

    func setPlaybackSource(_ source: DesktopVideoSettings.PlaybackSource) {
        updateVideo { $0.playbackSource = source }
    }

    func setCacheQuota(_ bytes: Int64) {
        host.videoCache.setQuota(bytes)
        updateVideo { $0.cacheQuotaBytes = bytes }
        refreshCache()
    }

    func cacheVideo(_ video: WallpaperVideo) {
        let key = video.url.absoluteString
        guard !caching.contains(key) else { return }
        caching.insert(key)
        cacheProgress[key] = 0
        Task {
            do {
                try await host.videoCache.cache(video.url) { fraction in
                    Task { @MainActor in self.cacheProgress[key] = fraction }
                }
                videoMessage = "Cached \(video.title)."
            } catch {
                videoMessage = "Could not cache \(video.title): \(error.localizedDescription)"
            }
            caching.remove(key)
            cacheProgress[key] = nil
            refreshCache()
        }
    }

    func removeCachedVideo(_ video: WallpaperVideo) {
        _ = host.videoCache.remove(video.url)
        refreshCache()
        videoMessage = "Removed \(video.title) from the cache."
    }

    func clearCache() {
        let freed = host.videoCache.clear()
        refreshCache()
        videoMessage = freed > 0 ? "Cleared \(Self.bytesText(freed)) of cached video." : "The cache was already empty."
    }

    func refreshSystemCacheStats() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let stats = SystemWallpaperCache.shared.stats()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.systemCacheBytes = stats.totalBytes
                self.systemCacheFileCount = stats.fileCount
                self.systemCacheReclaimableBytes = stats.reclaimableBytes
            }
        }
    }

    func clearSystemWallpaperCache() {
        guard !isClearingSystemCache else { return }
        isClearingSystemCache = true
        systemCacheMessage = ""
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = SystemWallpaperCache.shared.clearStale()
            let stats = SystemWallpaperCache.shared.stats()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isClearingSystemCache = false
                self.systemCacheBytes = stats.totalBytes
                self.systemCacheFileCount = stats.fileCount
                self.systemCacheReclaimableBytes = stats.reclaimableBytes
                self.systemCacheMessage = result.freedBytes > 0
                    ? "Freed \(Self.bytesText(result.freedBytes)) (\(result.removedCount) file(s))."
                    : "No stale cached files to clear."
            }
        }
    }

    static func bytesText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: Live feeds

    var feedToolRequirements: [(tool: String, kind: LiveFeedKind, installed: Bool)] {
        let kinds = Set(video.feeds.map(\.kind).filter { $0.needsExternalTool })
        return kinds.compactMap { kind in
            guard let tool = FeedToolchain.requiredTool(for: kind) else { return nil }
            return (tool, kind, FeedToolchain.isInstalled(tool))
        }.sorted { $0.tool < $1.tool }
    }

    func addFeed(title: String, urlString: String, durationMinutes: String) {
        let raw = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              let host = url.host,
              !host.isEmpty
        else {
            feedMessage = "Enter a full URL, for example https://example.com/live.m3u8."
            return
        }
        let kind = LiveFeedKind.detect(url)
        if kind == .mp4 || kind == .hls, scheme != "https" {
            feedMessage = "A direct video or HLS feed must use HTTPS."
            return
        }
        if kind == .rtsp, scheme != "rtsp" {
            feedMessage = "An RTSP camera URL starts with rtsp://."
            return
        }
        guard !video.feeds.contains(where: { $0.url == url }) else {
            feedMessage = "That feed is already in the list."
            return
        }
        let fallbackTitle = url.lastPathComponent.isEmpty ? kind.title : url.lastPathComponent
        let minutes = Double(durationMinutes.trimmingCharacters(in: .whitespaces))
        let feed = LiveFeed(title: title.trimmingCharacters(in: .whitespaces).isEmpty ? fallbackTitle : title,
                            url: url,
                            duration: (minutes ?? 0) > 0 ? (minutes ?? 0) * 60 : nil,
                            kind: kind)
        updateVideo { $0.feeds.append(feed) }
        feedMessage = kind.needsExternalTool
            ? "Added. \(kind.title) needs \(FeedToolchain.requiredTool(for: kind) ?? "an external tool"); install it below to play this feed."
            : "Added \(feed.title)."
    }

    func removeFeed(_ id: String) {
        updateVideo { $0.feeds.removeAll { $0.id == id } }
        feedMessage = ""
    }

    func copyInstallCommand(for tool: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(FeedToolchain.installCommand(for: tool), forType: .string)
        feedMessage = "Copied “\(FeedToolchain.installCommand(for: tool))”."
    }

    func revealCatalogue() {
        guard let path = video.cataloguePath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// The single Play/Pause button: resuming a guard pause needs the session override, while
    /// resuming a manual pause only needs the manual flag cleared.
    func primaryPlaybackAction() {
        if videoPaused, !pauseReasons.isEmpty, !isOverriding {
            host.videoWallpaper.overrideGuards()
        } else {
            host.videoWallpaper.toggleManualPause()
        }
    }

    func nextVideo() { host.videoWallpaper.next() }
    func previousVideo() { host.videoWallpaper.previous() }
    func togglePause() { host.videoWallpaper.toggleManualPause() }
    func overrideGuards() { host.videoWallpaper.overrideGuards() }
}

// MARK: - Pane

extension DesktopPicturePane {
    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(1, Int(seconds.rounded()))
        if total < 60 { return "\(total)s" }
        let minutes = total / 60
        let remainder = total % 60
        return remainder == 0 ? "\(minutes) min" : "\(minutes)m \(remainder)s"
    }
}

/// The main window's Wallpaper visual studio: gallery grids for Depth Scenes, Aerial Videos,
/// and Still Picture Packs, while Clock, Dock, and Layer fine-tuning live in the Right Inspector.
struct DesktopPicturePane: View {
    enum GalleryTab: String, CaseIterable, Identifiable {
        case depth = "Depth Scenes"
        case vinyl = "Vinyl"
        case video = "Aerial Videos"
        case still = "Still Packs"
        var id: String { rawValue }
    }

    @ObservedObject var model: DesktopPictureModel
    var onOpenInspectorTab: ((WidgetLibraryModel.StudioInspectorTab) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var tab: GalleryTab = .depth
    @State private var feedURL = ""
    @State private var feedTitle = ""

    private var isDark: Bool { colorScheme == .dark }

    private var activeIsCustom: Bool {
        model.depth.customPacks.contains(where: { $0.id == model.depth.activePackID })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerRow
                switch tab {
                case .depth:
                    depthGallery
                case .vinyl:
                    vinylGallery
                case .video:
                    videoGallery
                case .still:
                    stillGallery
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
        }
        .background(AppColor.bentoCanvas(isDark: isDark))
        .onAppear {
            model.refresh()
            model.refreshVideo()
        }
    }

    // MARK: - Vinyl Gallery

    private var vinylGallery: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                BentoToggleRow(
                    title: "Vinyl Turntable",
                    isOn: Binding(
                        get: { model.vinyl.isEnabled },
                        set: { model.setVinylEnabled($0) }
                    )
                )
                .frame(maxWidth: 230)

                Spacer(minLength: 8)

                BentoActionButton(title: "Vinyl Controls", symbol: "slider.horizontal.3", prominent: true) {
                    onOpenInspectorTab?(.vinyl)
                }
            }
            .padding(12)
            .bentoCardSurface(radius: 13)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 230, maximum: 340), spacing: 12)],
                spacing: 12
            ) {
                ForEach(VinylSceneVariant.allCases) { variant in
                    vinylCard(variant)
                }
            }

            Text("Live artwork from Music and Spotify, no login. The deck parks above the Dock, owns now-playing while it is on, and freezes when the desktop is covered.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func vinylCard(_ variant: VinylSceneVariant) -> some View {
        let selected = model.vinyl.isEnabled && model.vinyl.scene.variant == variant
        return Button {
            model.applyVinyl(variant: variant)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                // The live stage itself: the same deck, sleeve and plaque the desktop shows, with
                // the current record on it. It animates only while a song is playing.
                ZStack {
                    LinearGradient(
                        colors: variant == .afterHours
                            ? [Color(red: 0.55, green: 0.32, blue: 0.22), Color(red: 0.16, green: 0.09, blue: 0.06)]
                            : [Color(red: 0.90, green: 0.89, blue: 0.85), Color(red: 0.60, green: 0.58, blue: 0.54)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    VinylStageView(
                        config: VinylSceneConfig(variant: variant),
                        track: model.vinylTrack,
                        artwork: model.vinylArtwork,
                        sampledAt: model.vinylSampledAt,
                        animating: model.vinyl.isEnabled && (model.vinylTrack?.snapshot.isPlaying ?? false)
                    )
                }
                .frame(height: 132)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(variant.title)
                            .font(.callout.weight(.semibold))
                        Text(variant.subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(AppColor.skyAccent)
                    }
                }
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppColor.bentoElevated(isDark: isDark))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        selected ? AppColor.skyAccent : AppColor.bentoHairline(isDark: isDark),
                        lineWidth: selected ? 1.5 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .help(variant.subtitle)
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Wallpaper")
                    .font(.title2.weight(.semibold))
                Text("Pick a 4-layer Depth Scene, a Vinyl turntable, an Aerial video, or a solar still pack. Fine-tune Clock, Dock and Vinyl layers in the inspector.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            BentoPillPicker(options: GalleryTab.allCases, selection: $tab, label: \.rawValue)
        }
    }

    // MARK: - Depth Scenes Visual Grid

    private var depthGallery: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                BentoToggleRow(
                    title: "4-Layer Depth Engine",
                    isOn: Binding(
                        get: { model.depth.hasActiveDisplays },
                        set: { model.setDepthEnabled($0) }
                    )
                )
                .frame(maxWidth: 230)

                Spacer(minLength: 8)

                BentoActionButton(title: "Attach Custom Photo…", symbol: "photo.badge.plus") {
                    model.importCustomDepthPhoto()
                }
                .disabled(model.depthBusy)

                BentoActionButton(title: "Import 4-Phase Folder…", symbol: "folder.badge.plus") {
                    model.importCustomDepthFolder()
                }
                .disabled(model.depthBusy)

                BentoActionButton(title: "Clock & Dock", symbol: "slider.horizontal.3", prominent: true) {
                    onOpenInspectorTab?(.clock)
                }
            }
            .padding(12)
            .bentoCardSurface(radius: 13)

            if !model.depthMessage.isEmpty {
                Text(model.depthMessage)
                    .font(.caption)
                    .foregroundStyle(AppColor.skyText(isDark: isDark))
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 230, maximum: 340), spacing: 12)],
                spacing: 12
            ) {
                ForEach(model.depthPacks) { pack in
                    depthPackCard(pack)
                }
            }

            if activeIsCustom || model.connectedDisplays.count > 1 {
                HStack(spacing: 12) {
                    if model.connectedDisplays.count > 1 {
                        ForEach(model.connectedDisplays, id: \.uuid) { display in
                            HStack(spacing: 6) {
                                Text(display.name)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Picker(display.name, selection: Binding(
                                    get: {
                                        model.depth.displaySceneAssignments[display.uuid]
                                            ?? model.depth.preset(forDisplayUUID: display.uuid)?.packId
                                            ?? "__default__"
                                    },
                                    set: { value in
                                        model.setDisplaySceneAssignment(
                                            displayUUID: display.uuid,
                                            packID: value == "__default__" ? nil : value
                                        )
                                    }
                                )) {
                                    Text("Follow default").tag("__default__")
                                    ForEach(model.depthPacks) { pack in
                                        Text(pack.name).tag(pack.id)
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)
                                .frame(maxWidth: 150)
                            }
                        }
                    }

                    Spacer(minLength: 0)

                    if activeIsCustom {
                        BentoActionButton(title: "Custom Mask PNG…") {
                            model.setCustomMaskOverride()
                        }
                        BentoActionButton(title: "Remove", role: .destructive) {
                            model.deleteActiveCustomPack()
                        }
                    }
                }
                .padding(12)
                .bentoCardSurface(radius: 13)
            }
        }
    }

    private func depthPackCard(_ pack: DepthScenePack) -> some View {
        let active = model.depth.activePackID == pack.id && model.depth.hasActiveDisplays
        let selected = model.depth.activePackID == pack.id
        let previewPhase = pack.resolvedPhase(
            at: Date(),
            overridePhase: model.depth.phaseOverride,
            overrideMinutes: model.depth.scrubberMinutes,
            latitude: model.depth.latitude,
            longitude: model.depth.longitude
        ) ?? pack.phases.first
        let thumbURL = previewPhase.flatMap { model.resolveDepthAssetURL($0.baseUrl) }

        return Button {
            model.setDepthPack(pack.id)
            if !model.depth.hasActiveDisplays {
                model.setDepthEnabled(true)
            }
            onOpenInspectorTab?(.scene)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    Color.clear
                        .aspectRatio(16 / 10, contentMode: .fit)
                        .overlay {
                            CachedThumbnailView(url: thumbURL, maxPixelSize: 560) {
                                LinearGradient(
                                    colors: [AppColor.bentoElevated(isDark: true), AppColor.bentoStageWell(isDark: isDark)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            }
                        }
                        .clipped()

                    AppStatusBadge(
                        text: active ? "Active" : (pack.isCustom ? "Custom" : "4-Layer Depth"),
                        tone: active ? .positive : .accent
                    )
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(8)
                }

                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pack.name)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                        Text("\(pack.phases.count) phase(s) · Depth clock & cutout")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text(selected ? "Selected" : "Apply")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppColor.skyText(isDark: isDark))
                }
                .padding(11)
            }
            .bentoCardSurface(radius: 14, selected: selected)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Aerial Videos Gallery

    private var videoGallery: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                BentoToggleRow(
                    title: "Live Video Engine",
                    isOn: Binding(
                        get: { model.video.isEnabled },
                        set: { model.setVideoEnabled($0) }
                    )
                )
                .frame(maxWidth: 210)

                Spacer(minLength: 8)

                BentoActionButton(title: model.videoTelemetry.videoPaused ? "Play" : "Pause", symbol: model.videoTelemetry.videoPaused ? "play.fill" : "pause.fill") {
                    model.primaryPlaybackAction()
                }
                .disabled(!model.video.isEnabled)

                BentoActionButton(title: "Videos Folder…", symbol: "folder") {
                    model.chooseVideosFolder()
                }

                BentoActionButton(title: "Import Catalogue…", symbol: "square.and.arrow.down", prominent: true) {
                    model.importCatalogue()
                }
            }
            .padding(12)
            .bentoCardSurface(radius: 13)

            if model.filteredCatalogue.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("No Aerial Catalogue Loaded")
                        .font(.headline)
                    Text("Choose a folder of .mp4/.mov clips or import an Aerial videos.json catalogue to browse video scenes visually.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    HStack(spacing: 8) {
                        BentoActionButton(title: "Import Aerial Catalogue…", symbol: "square.and.arrow.down", prominent: true) {
                            model.importCatalogue()
                        }
                        BentoActionButton(title: "Choose Videos Folder…", symbol: "folder") {
                            model.chooseVideosFolder()
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 44)
                .bentoCardSurface(radius: 14)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 12)],
                    spacing: 12
                ) {
                    ForEach(model.filteredCatalogue.prefix(60)) { video in
                        aerialVideoCard(video)
                    }
                }
            }

            // Live Stream Feeds
            VStack(alignment: .leading, spacing: 8) {
                Text("Live Streams (.mp4 / HLS .m3u8)")
                    .font(.callout.weight(.semibold))
                HStack(spacing: 8) {
                    TextField("https://example.com/stream.m3u8", text: $feedURL)
                        .textFieldStyle(.roundedBorder)
                    TextField("Title", text: $feedTitle)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 140)
                    BentoActionButton(title: "Add Feed", prominent: true) {
                        model.addFeed(title: feedTitle, urlString: feedURL, durationMinutes: "")
                        feedURL = ""
                        feedTitle = ""
                    }
                    .disabled(feedURL.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !model.video.feeds.isEmpty {
                    ForEach(model.video.feeds) { feed in
                        HStack {
                            Text(feed.title).font(.caption.weight(.semibold))
                            Text(feed.kind.title).font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            BentoActionButton(title: "Remove", role: .destructive) {
                                model.removeFeed(feed.id)
                            }
                        }
                    }
                }
                if !model.feedMessage.isEmpty {
                    Text(model.feedMessage).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(13)
            .bentoCardSurface(radius: 14)
        }
    }

    private func aerialVideoCard(_ video: WallpaperVideo) -> some View {
        let cached = model.isCached(video)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [AppColor.bentoElevated(isDark: true), AppColor.bentoStageWell(isDark: isDark)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .overlay {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(.white.opacity(0.78))
                    }
                if cached {
                    AppStatusBadge(text: "Cached", tone: .positive)
                        .padding(8)
                }
            }

            Text(video.title)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
            HStack {
                Text(video.pack ?? video.timeOfDay?.title ?? video.scene?.capitalized ?? "Aerial")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                BentoActionButton(title: "Play", prominent: true) {
                    model.play(video)
                }
                if !cached {
                    BentoActionButton(title: "Cache") {
                        model.cacheVideo(video)
                    }
                }
            }
        }
        .padding(10)
        .bentoCardSurface(radius: 14)
    }

    // MARK: - Still Packs Gallery

    private var stillGallery: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                BentoPillPicker(
                    options: WallpaperMode.allCases,
                    selection: Binding(
                        get: { model.mode },
                        set: { model.setMode($0) }
                    ),
                    label: \.title
                )
                Spacer(minLength: 8)
                BentoActionButton(title: model.folder.isEmpty ? "Choose Folder…" : "Change Folder…", symbol: "folder", prominent: true) {
                    model.chooseFolder()
                }
                if !model.folder.isEmpty {
                    BentoActionButton(title: "Show in Finder") { model.revealFolder() }
                    BentoActionButton(title: "Built-in Pack") { model.clearFolder() }
                }
            }
            .padding(12)
            .bentoCardSurface(radius: 13)

            VStack(alignment: .leading, spacing: 10) {
                if model.folder.isEmpty {
                    Picker("Environment", selection: Binding(
                        get: { model.terrain },
                        set: { model.setTerrain($0) }
                    )) {
                        ForEach(WallpaperTerrain.allCases, id: \.self) { terrain in
                            Text(terrain.rawValue.capitalized).tag(terrain)
                        }
                    }
                    .pickerStyle(.menu)
                }
                Text(model.summary)
                    .font(.callout.weight(.medium))
                if !model.restoreMessage.isEmpty {
                    Text(model.restoreMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(["Dawn", "Day", "Golden", "Dusk", "Night"], id: \.self) { phase in
                        VStack(alignment: .leading, spacing: 6) {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(phaseSwatchGradient(phase))
                                .aspectRatio(16 / 10, contentMode: .fit)
                                .overlay(alignment: .bottomLeading) {
                                    Text(phase)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(8)
                                }
                        }
                    }
                }
            }
            .padding(14)
            .bentoCardSurface(radius: 14)
        }
    }

    private func phaseSwatchGradient(_ phase: String) -> LinearGradient {
        let colors: [Color] = switch phase {
        case "Dawn": [Color(red: 0.25, green: 0.27, blue: 0.45), Color(red: 0.90, green: 0.56, blue: 0.43)]
        case "Day": [Color(red: 0.16, green: 0.48, blue: 0.78), Color(red: 0.45, green: 0.78, blue: 0.96)]
        case "Golden": [Color(red: 0.34, green: 0.24, blue: 0.38), Color(red: 0.95, green: 0.63, blue: 0.27)]
        case "Dusk": [Color(red: 0.14, green: 0.17, blue: 0.32), Color(red: 0.54, green: 0.28, blue: 0.46)]
        default: [Color(red: 0.05, green: 0.07, blue: 0.15), Color(red: 0.12, green: 0.18, blue: 0.30)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
