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
    /// The folder name, the picture the mode resolves to, and the phase driving it — read from
    /// the engine, so the pane never claims a picture the engine would not paint.
    @Published private(set) var summary: String
    @Published private(set) var lockScreenEnabled: Bool
    @Published private(set) var lockScreenDetail: LockScreenDetail
    /// The cards the lock surface draws, in `LockScreenWidget.allCases` order.
    @Published private(set) var lockScreenWidgets: [LockScreenWidget] = LockScreenWidget.allCases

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

    // Aerial catalogue, cache and feeds
    @Published var catalogFilter = AerialCatalogFilter()
    @Published private(set) var cacheBytes: Int64 = 0
    @Published private(set) var caching: Set<String> = []
    @Published private(set) var cacheProgress: [String: Double] = [:]
    @Published private(set) var feedMessage = ""

    private let host: HostApp
    private var videoObserver: NSObjectProtocol?
    private var overlayObserver: NSObjectProtocol?
    private var depthObserver: NSObjectProtocol?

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
        refresh()
        refreshVideo()
        refreshCache()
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
    }

    deinit {
        if let videoObserver { NotificationCenter.default.removeObserver(videoObserver) }
        if let overlayObserver { NotificationCenter.default.removeObserver(overlayObserver) }
        if let depthObserver { NotificationCenter.default.removeObserver(depthObserver) }
    }

    // MARK: Still scenes

    func setMode(_ mode: WallpaperMode) {
        if mode.isActive {
            host.deactivateOtherWallpaperEngines(except: .still)
        }
        host.wallpaper.setMode(mode)
        refresh()
        refreshVideo()
        refreshDepth()
    }

    /// Asks for a folder of pictures. Cancelling keeps whatever was configured.
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        panel.message = "Choose a folder of pictures. Wijeti looks for dawn.jpg, day.jpg, golden.jpg, dusk.jpg, night.jpg and default.jpg."
        if let current = host.wallpaper.settings.folderURL {
            panel.directoryURL = current
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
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
        let settings = host.wallpaper.settings
        mode = settings.mode
        folder = settings.folderPath ?? ""
        lockScreenEnabled = host.lockScreen.settings.enabled
        lockScreenDetail = host.lockScreen.settings.detail
        lockScreenWidgets = host.lockScreen.settings.widgets
        guard settings.mode.isActive else {
            summary = "Off — your desktop picture is untouched."
            return
        }
        guard settings.folderURL != nil else {
            summary = "Choose a folder of pictures to follow."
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

/// The main window's Wallpaper page: the still scenes, the live video engine and the guards
/// that keep either of them from costing battery when the desktop is not being looked at.
struct DesktopPicturePane: View {
    @ObservedObject var model: DesktopPictureModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AppPaneHeading(
                title: "Wallpaper",
                subtitle: "Live video scenes, or a picture pack that follows the sun and the sky."
            )
            .padding(.horizontal, AppMetrics.windowGutter)
            .padding(.top, 18)
            .padding(.bottom, AppMetrics.sectionSpacing)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: AppMetrics.sectionSpacing) {
                    DesktopDepthSectionView(model: model)
                    DesktopVideoSectionView(model: model, telemetry: model.videoTelemetry)
                    DesktopOverlaySectionView(model: model)
                    DesktopStillSectionView(model: model)
                }
                .padding(.horizontal, AppMetrics.windowGutter)
                .padding(.top, AppMetrics.sectionSpacing)
                .padding(.bottom, 20)
            }
        }
        .background(AppColor.windowSurface)
        .onAppear {
            model.refresh()
            model.refreshVideo()
        }
    }
}
