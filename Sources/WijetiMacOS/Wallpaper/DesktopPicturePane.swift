import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WijetiCore

// MARK: - Model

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
    @Published private(set) var videoCount = 0
    @Published private(set) var videoStatus = ""
    @Published private(set) var videoPaused = false
    @Published private(set) var pauseReasons: [PauseReason] = []
    @Published private(set) var videoCoverage: Double = 0
    @Published private(set) var isOverriding = false
    @Published private(set) var videoMessage = ""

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
            if host.videoWallpaper.isEnabled { host.videoWallpaper.setEnabled(false) }
            if host.depthWallpaper.isEnabled { host.depthWallpaper.setEnabled(false) }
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
        video = controller.settings
        videoCount = controller.playlistCount
        videoPaused = controller.playbackPaused
        pauseReasons = controller.lastReasons
        videoCoverage = controller.conditions.coverage
        isOverriding = controller.isOverriding

        guard video.isEnabled else {
            videoStatus = "Off — your desktop picture is untouched."
            return
        }
        guard videoCount > 0 else {
            videoStatus = "No videos yet. Choose a folder or import an Aerial catalogue."
            return
        }
        let title = controller.currentTitle ?? "—"
        var parts = ["\(videoCount) video(s)", video.arrangement.title, title]
        if videoPaused {
            let reasons = pauseReasons.map(\.title).joined(separator: ", ")
            parts.append(isOverriding ? "paused" : "paused: \(reasons.isEmpty ? "manual" : reasons)")
        } else {
            parts.append(String(format: "%.2f×", video.clampedRate))
        }
        videoStatus = parts.joined(separator: " · ")
        host.overlay.setLocationCaption(controller.currentTitle)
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
            // One engine at a time: the still picture, depth scenes, and video all own the desktop.
            host.wallpaper.setMode(.off)
            if host.depthWallpaper.isEnabled { host.depthWallpaper.setEnabled(false) }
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
            host.wallpaper.setMode(.off)
            if host.videoWallpaper.isEnabled { host.videoWallpaper.setEnabled(false) }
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
        let packID = depth.packID(forDisplayUUID: uuid)
        let resolved = depthPacks.first { $0.id == packID } ?? depthPacks.first
        return resolved?.resolvedPhase(
            at: Date(),
            overridePhase: depth.phaseOverride,
            overrideMinutes: depth.scrubberMinutes,
            latitude: depth.latitude,
            longitude: depth.longitude
        )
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

    func addFeed(title: String, urlString: String, durationSeconds: String) {
        let raw = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased() else {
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
        let seconds = Double(durationSeconds.trimmingCharacters(in: .whitespaces))
        let feed = LiveFeed(title: title.trimmingCharacters(in: .whitespaces).isEmpty ? fallbackTitle : title,
                            url: url,
                            duration: (seconds ?? 0) > 0 ? seconds : nil,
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
                    DepthScenesCard(model: model)
                    videoCard
                    catalogueCard
                    cacheCard
                    playbackCard
                    guardsCard
                    overlayCard
                    pictureCard
                    lockScreenCard
                    followsCard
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

    // MARK: Live video

    private var videoCard: some View {
        PaneCard(
            title: "Live video",
            note: "A video plays behind your widgets on every display, hardware-decoded and looped. Turning it on turns the still picture off; turning it off restores your own wallpaper."
        ) {
            Toggle("Live video wallpaper", isOn: Binding(
                get: { model.video.isEnabled },
                set: { model.setVideoEnabled($0) }
            ))

            Text(model.videoStatus)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button(model.video.videosFolder == nil ? "Choose Videos Folder…" : "Change Videos Folder…") {
                    model.chooseVideosFolder()
                }
                Button("Import Aerial Catalogue…") { model.importCatalogue() }
                if model.video.videosFolder != nil {
                    Button("No Folder") { model.clearVideosFolder() }
                }
                if !model.video.playlist.isEmpty {
                    Button("Clear Catalogue") { model.clearCatalogue() }
                }
                Spacer(minLength: 0)
            }

            if let path = model.video.videosFolder {
                Text((path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
            }
            if let path = model.video.cataloguePath {
                HStack(spacing: 6) {
                    Text("Catalogue: \((path as NSString).lastPathComponent)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Button("Reveal") { model.revealCatalogue() }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
            if !model.videoMessage.isEmpty {
                Text(model.videoMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            SettingsPickerRow(title: "Displays") {
                Picker("Displays", selection: Binding(
                    get: { model.video.arrangement },
                    set: { arrangement in model.updateVideo { $0.arrangement = arrangement } }
                )) {
                    ForEach(DisplayArrangement.allCases, id: \.self) { arrangement in
                        Text(arrangement.title).tag(arrangement)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
            }

            SliderRow(
                title: "Speed",
                value: model.video.clampedRate,
                range: 0.25...2.0,
                step: 0.05,
                valueText: String(format: "%.2f×", model.video.clampedRate),
                set: { rate in model.updateVideo { $0.playbackRate = rate } }
            )

            SettingsPickerRow(title: "Rotation") {
                Picker("Rotation", selection: Binding(
                    get: { model.video.clampedRotation },
                    set: { rotation in model.updateVideo { $0.rotation = rotation } }
                )) {
                    Text("0°").tag(0)
                    Text("90°").tag(90)
                    Text("180°").tag(180)
                    Text("270°").tag(270)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 260)
            }

            SettingsPickerRow(title: "Transition") {
                Picker("Transition", selection: Binding(
                    get: { model.video.transition },
                    set: { transition in model.updateVideo { $0.transition = transition } }
                )) {
                    Text("Cut").tag(DesktopVideoSettings.Transition.cut)
                    Text("Cross-fade").tag(DesktopVideoSettings.Transition.crossfade)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 220)
            }

            if model.video.transition == .crossfade {
                SliderRow(
                    title: "Fade",
                    value: model.video.transitionDuration,
                    range: 0.2...3,
                    step: 0.1,
                    valueText: String(format: "%.1f s", model.video.transitionDuration),
                    set: { duration in model.updateVideo { $0.transitionDuration = duration } }
                )
            }
        }
    }

    private var playbackCard: some View {
        PaneCard(
            title: "Auto-advance",
            note: "Advances the playlist on every display at the chosen interval — even while paused or auto-paused, so a paused wallpaper doesn’t show the same frame forever."
        ) {
            Toggle("Change video periodically", isOn: Binding(
                get: { model.video.autoAdvance },
                set: { on in model.updateVideo { $0.autoAdvance = on } }
            ))
            if model.video.autoAdvance {
                SliderRow(
                    title: "Every",
                    value: model.video.clampedInterval,
                    range: 30...600,
                    step: 15,
                    valueText: "\(Int(model.video.clampedInterval / 60)) min",
                    set: { interval in model.updateVideo { $0.autoAdvanceInterval = interval } }
                )
            }
            Toggle("Advance while paused", isOn: Binding(
                get: { model.video.advanceWhilePaused },
                set: { on in model.updateVideo { $0.advanceWhilePaused = on } }
            ))

            HStack(spacing: 10) {
                Button(model.videoPaused ? "Play" : "Pause") { model.togglePause() }
                    .disabled(!model.video.isEnabled)
                Button("Previous") { model.previousVideo() }
                    .disabled(!model.video.isEnabled || model.videoCount == 0)
                Button("Next") { model.nextVideo() }
                    .disabled(!model.video.isEnabled || model.videoCount == 0)
                if model.isOverriding {
                    Button("Let Guards Pause Again") { model.overrideGuards() }
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Guards

    private var guardsCard: some View {
        PaneCard(
            title: "Auto-pause",
            note: "Stops decoding when the picture is not being looked at, or when the Mac needs the cycles. Playback resumes as soon as the condition clears."
        ) {
            Toggle("Pause when wallpaper is hidden", isOn: Binding(
                get: { model.video.guards.pauseWhenCovered },
                set: { on in model.updateGuards { $0.pauseWhenCovered = on } }
            ))
            if model.video.guards.pauseWhenCovered {
                SliderRow(
                    title: "Covered",
                    value: model.video.guards.clampedThreshold,
                    range: 0.2...1.0,
                    step: 0.05,
                    valueText: "\(Int((model.video.guards.clampedThreshold * 100).rounded()))%",
                    set: { threshold in model.updateGuards { $0.coverageThreshold = threshold } }
                )
                Text(String(format: "Right now: %.0f%% of the busiest display is covered.", model.videoCoverage * 100))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Divider()

            Toggle("Pause on battery", isOn: Binding(
                get: { model.video.guards.pauseOnBattery },
                set: { on in model.updateGuards { $0.pauseOnBattery = on } }
            ))
            Toggle("Pause in Low Power Mode", isOn: Binding(
                get: { model.video.guards.pauseInLowPowerMode },
                set: { on in model.updateGuards { $0.pauseInLowPowerMode = on } }
            ))
            Toggle("Pause under thermal pressure", isOn: Binding(
                get: { model.video.guards.pauseUnderThermalPressure },
                set: { on in model.updateGuards { $0.pauseUnderThermalPressure = on } }
            ))
            Toggle("Pause while the camera is in use", isOn: Binding(
                get: { model.video.guards.pauseWhileCameraInUse },
                set: { on in model.updateGuards { $0.pauseWhileCameraInUse = on } }
            ))

            if !model.pauseReasons.isEmpty, model.video.isEnabled {
                Text("Paused: " + model.pauseReasons.map(\.title).joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(AppTone.warning.color)
            }
        }
    }

    private var catalogueCard: some View {
        AerialCatalogueCard(model: model)
    }

    private var cacheCard: some View {
        VideoCacheCard(model: model)
    }

    private var overlayCard: some View {
        OverlayEditorCard(model: model)
    }

    // MARK: Still scenes

    private var pictureCard: some View {
        PaneCard(
            title: "Picture pack",
            note: "Off is the default and touches nothing. Turning it off again puts your own pictures back on every display. This is the still engine; it is turned off automatically when live video is on."
        ) {
            Picker("Follow", selection: Binding(
                get: { model.mode },
                set: { model.setMode($0) }
            )) {
                ForEach(WallpaperMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 10) {
                Button(model.folder.isEmpty ? "Choose Folder…" : "Change Folder…") {
                    model.chooseFolder()
                }
                .buttonStyle(.bordered)
                Button("Show in Finder") { model.revealFolder() }
                    .buttonStyle(.bordered)
                    .disabled(model.folder.isEmpty)
                if !model.folder.isEmpty {
                    Button("Use the Built-in Pack") { model.clearFolder() }
                        .buttonStyle(.bordered)
                }
                Spacer(minLength: 0)
            }

            Text(model.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !model.folder.isEmpty {
                Text((model.folder as NSString).abbreviatingWithTildeInPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.folder)
            }
        }
    }

    private var lockScreenCard: some View {
        PaneCard(
            title: "Lock screen",
            note: "macOS has no third-party lock-screen widget API, so these cards are drawn over the lock UI by a panel the system will show while locked. They sit wherever you place them in the studio, within limits that keep them clear of the clock and the password field, and stay hidden during Fast User Switching and before login."
        ) {
            Toggle("Show the lock-screen cards", isOn: Binding(
                get: { model.lockScreenEnabled },
                set: { model.setLockScreenEnabled($0) }
            ))

            Picker("Event detail", selection: Binding(
                get: { model.lockScreenDetail },
                set: { model.setLockScreenDetail($0) }
            )) {
                Text("Busy only").tag(LockScreenDetail.busyOnly)
                Text("Titles").tag(LockScreenDetail.titles)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!model.lockScreenEnabled)
            .help("Busy only hides event names until you are back in; Titles shows them on the lock surface.")

            VStack(alignment: .leading, spacing: 6) {
                Text("Cards")
                    .font(.callout.weight(.medium))
                ForEach(LockScreenWidget.allCases) { widget in
                    Toggle(widget.title, isOn: Binding(
                        get: { model.lockScreenWidgets.contains(widget) },
                        set: { model.setLockScreenWidget(widget, enabled: $0) }
                    ))
                    .toggleStyle(.checkbox)
                    .disabled(!model.lockScreenEnabled)
                    .help(widget.detail)
                }
            }
            .padding(.top, 4)

            HStack(spacing: 8) {
                Button("Design…") { model.openLockScreenStudio() }
                    .disabled(!model.lockScreenEnabled)
                    .help("Choose cards, place them on a live preview, and apply a preset.")
                Text("Cards, placement and size.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 2)
        }
    }

    private var followsCard: some View {
        PaneCard(
            title: "How it follows",
            note: "A pack names its pictures after the five phases (dawn, day, golden, dusk, night) and may add sky files such as rain.jpg or snow.jpg. default.jpg is the fallback."
        ) {
            Text("Time uses the sun where you are; Weather uses the sky KatiKati reports. Wijeti repaints at each phase boundary, when the display layout changes, and when the bridge reports a new hand-off. It never repaints on a timer.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Aerial catalogue, cache and feeds

private struct AerialCatalogueCard: View {
    @ObservedObject var model: DesktopPictureModel
    @State private var tab = 0

    var body: some View {
        PaneCard(
            title: "Aerial catalogue",
            note: "Browse imported Aerial packs by time of day, scene or pack; cache a scene for offline playback, or add a live mp4/HLS stream."
        ) {
            Picker("Section", selection: $tab) {
                Text("Catalogue").tag(0)
                Text("Live Feeds").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 280)

            if tab == 0 { catalogue } else { feeds }
        }
    }

    // MARK: Catalogue

    private var catalogue: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.catalogueVideos.isEmpty {
                Text("No Aerial catalogue yet. Import a videos.json or a community entries.json above; packs add to each other and keep their own name for filtering.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                filterBar
                if model.filteredCatalogue.isEmpty {
                    Text("No scenes match these filters.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 10)],
                                  alignment: .leading, spacing: 10) {
                            ForEach(model.filteredCatalogue) { video in
                                CachedSceneTile(model: model, video: video)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(maxHeight: 320)
                }
                licenceNotice
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            Menu("Time: \(model.catalogFilter.phase?.title ?? "Any")") {
                Button("Any time") { model.catalogFilter.phase = nil }
                ForEach(model.cataloguePhases, id: \.self) { phase in
                    Button(phase.title) { model.catalogFilter.phase = phase }
                }
            }
            .frame(maxWidth: 170)

            Menu("Scene: \(model.catalogFilter.scene ?? "Any")") {
                Button("Any scene") { model.catalogFilter.scene = nil }
                ForEach(model.catalogueScenes, id: \.self) { scene in
                    Button(scene.capitalized) { model.catalogFilter.scene = scene }
                }
            }
            .frame(maxWidth: 180)

            Menu("Pack: \(model.catalogFilter.pack ?? "All")") {
                Button("All packs") { model.catalogFilter.pack = nil }
                ForEach(model.cataloguePacks, id: \.self) { pack in
                    Button(pack) { model.catalogFilter.pack = pack }
                }
            }
            .frame(maxWidth: 180)

            Toggle("Cached only", isOn: $model.catalogFilter.cachedOnly)
                .toggleStyle(.checkbox)

            Spacer(minLength: 0)

            Text("\(model.filteredCatalogue.count) of \(model.catalogueVideos.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            if model.catalogFilter.isActive {
                Button("Reset") { model.catalogFilter = AerialCatalogFilter() }
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
    }

    private var licenceNotice: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            Text("Licence notices")
                .font(.caption.weight(.semibold))
            Text("Aerial footage remains the property of its rights holders (Apple's aerial screensavers). Wijeti uses the MIT-licensed Aerial project's manifest format and does not redistribute footage. Community expansion packs are third-party works under their own licences; check a pack's terms before caching or redistributing its scenes.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !model.cataloguePacks.isEmpty {
                Text("Loaded packs: \(model.cataloguePacks.joined(separator: ", "))")
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            }
        }
    }

    // MARK: Feeds

    private var feeds: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("https://example.com/live.m3u8 or .mp4", text: $url)
                    .textFieldStyle(.roundedBorder)
                TextField("Title", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 130)
                TextField("Minutes", text: $duration)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 70)
                Button("Add") {
                    model.addFeed(title: title, urlString: url, durationSeconds: duration)
                    url = ""; title = ""; duration = ""
                }
                .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if model.video.feeds.isEmpty {
                Text("No live feeds yet. Direct mp4 and HLS (.m3u8) URLs play in the wallpaper like a normal scene.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.video.feeds) { feed in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(feed.title).font(.callout.weight(.medium))
                                Text(feed.kind.title)
                                    .font(.system(size: 9, weight: .semibold))
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(Capsule().fill(AppColor.chipFill))
                                if let duration = feed.duration {
                                    Text("\(Int(duration / 60)) min")
                                        .font(.caption).foregroundStyle(.tertiary)
                                }
                            }
                            Text(feed.url.absoluteString)
                                .font(.caption.monospaced())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                        Button("Remove") { model.removeFeed(feed.id) }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
            }

            if !model.feedToolRequirements.isEmpty {
                Divider()
                ForEach(model.feedToolRequirements, id: \.tool) { requirement in
                    HStack(spacing: 8) {
                        Text(requirement.tool)
                            .font(.callout.monospaced())
                        Text(requirement.installed ? "Installed" : "Not installed")
                            .font(.caption)
                            .foregroundStyle(requirement.installed ? Color.green : Color.orange)
                        Spacer(minLength: 0)
                        if !requirement.installed {
                            Text(FeedToolchain.installCommand(for: requirement.tool))
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                            Button("Copy") { model.copyInstallCommand(for: requirement.tool) }
                                .buttonStyle(.link)
                                .font(.caption)
                        }
                    }
                }
            }

            Text("RTSP cameras and YouTube Live are remembered here, but this build does not pipe them into AVPlayer: they need ffmpeg or yt-dlp, and honest playback needs more than detection. Direct mp4 and HLS feeds play now.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            if !model.feedMessage.isEmpty {
                Text(model.feedMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @State private var url = ""
    @State private var title = ""
    @State private var duration = ""
}

private struct CachedSceneTile: View {
    @ObservedObject var model: DesktopPictureModel
    let video: WallpaperVideo

    private var key: String { video.url.absoluteString }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(video.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                Spacer(minLength: 0)
                if model.isCached(video) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.green)
                        .help("Cached on disk")
                }
            }
            if let caption = video.caption, !caption.isEmpty {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 4) {
                if let phase = video.timeOfDay {
                    badge(phase.title)
                }
                if let scene = video.scene {
                    badge(scene.capitalized)
                }
            }
            HStack(spacing: 8) {
                Button("Use") { model.play(video) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                if let progress = model.cacheProgress[key] {
                    ProgressView(value: progress)
                        .frame(width: 72)
                        .controlSize(.small)
                } else if model.isCached(video) {
                    Button("Remove") { model.removeCachedVideo(video) }
                        .buttonStyle(.link)
                        .font(.caption)
                } else {
                    Button("Cache") { model.cacheVideo(video) }
                        .buttonStyle(.link)
                        .font(.caption)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(AppColor.chipFill)
        )
        .contextMenu {
            Button("Play") { model.play(video) }
            if model.isCached(video) {
                Button("Remove from Cache") { model.removeCachedVideo(video) }
            } else {
                Button("Cache Locally") { model.cacheVideo(video) }
            }
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .medium))
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Capsule().fill(AppColor.chipFill))
            .foregroundStyle(.secondary)
    }
}

private struct VideoCacheCard: View {
    @ObservedObject var model: DesktopPictureModel

    var body: some View {
        PaneCard(
            title: "Video cache",
            note: "Cached scenes play from disk and survive relaunches. The quota is enforced least-recently-used first, and clearing the cache never touches your own files."
        ) {
            SettingsPickerRow(title: "Playback") {
                Picker("Playback", selection: Binding(
                    get: { model.video.playbackSource },
                    set: { model.setPlaybackSource($0) }
                )) {
                    Text("Stream").tag(DesktopVideoSettings.PlaybackSource.stream)
                    Text("Cache locally").tag(DesktopVideoSettings.PlaybackSource.cache)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 240)
            }

            SliderRow(
                title: "Quota",
                value: Double(model.video.clampedCacheQuota) / 1_073_741_824,
                range: 1...100,
                step: 1,
                valueText: "\(Int(Double(model.video.clampedCacheQuota) / 1_073_741_824)) GB",
                set: { gigabytes in
                    model.setCacheQuota(Int64(gigabytes.rounded()) * 1_073_741_824)
                }
            )

            HStack(spacing: 10) {
                Text("Cached: \(DesktopPictureModel.bytesText(model.cacheBytes))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Clear Cache") { model.clearCache() }
                    .disabled(model.cacheBytes == 0)
            }

            if !model.videoMessage.isEmpty {
                Text(model.videoMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Overlay editor

/// The 7-zone HUD editor: drop a module on a zone, then style it in the inspector. The
/// preview uses the same fonts, colour parsing and margins as the live overlay window.
private struct OverlayEditorCard: View {
    @ObservedObject var model: DesktopPictureModel
    @State private var selectedID: String?

    private var selected: OverlayModule? {
        model.overlay.modules.first { $0.id == selectedID }
    }

    var body: some View {
        PaneCard(
            title: "Overlays",
            note: "A quiet HUD above the wallpaper and below your windows. One module per zone; drag a module onto another zone to move it."
        ) {
            Toggle("Show the overlay", isOn: Binding(
                get: { model.overlay.isEnabled },
                set: { model.setOverlayEnabled($0) }
            ))

            zoneGrid

            HStack(spacing: 10) {
                Menu("Add module") {
                    ForEach(OverlayModuleKind.allCases, id: \.self) { kind in
                        Button(kind.title) {
                            model.addOverlayModule(kind)
                            selectedID = model.overlay.modules.last?.id
                        }
                    }
                }
                .frame(maxWidth: 180)
                if let selected {
                    Button("Remove \(selected.kind.title)") {
                        model.removeOverlayModule(selected.id)
                        selectedID = nil
                    }
                }
                Spacer(minLength: 0)
            }

            if let selected {
                inspector(selected)
            } else {
                Text("Select a zone to style its module.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var zoneGrid: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(0..<3, id: \.self) { column in
                        if let zone = OverlayZone.zone(row: row, column: column) {
                            zoneCell(zone)
                        } else {
                            Color.clear.frame(height: 44)
                        }
                    }
                }
            }
        }
    }

    private func zoneCell(_ zone: OverlayZone) -> some View {
        let module = model.overlay.modules(in: zone).last
        let isSelected = module.map { $0.id == selectedID } ?? false
        let content = VStack(spacing: 2) {
            Text(zone.title.uppercased())
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.tertiary)
            Text(module?.kind.title ?? "Empty")
                .font(.caption.weight(module == nil ? .regular : .medium))
                .foregroundStyle(module == nil ? .tertiary : .primary)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : AppColor.chipFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.7) : Color.clear)
        )
        // The hit area has to be the whole cell: text-only hit testing made most of a zone
        // ignore both the click and the drop.
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture { selectedID = module?.id }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first, !id.isEmpty else { return false }
            model.moveOverlayModule(id, to: zone)
            selectedID = id
            return true
        }
        // `.draggable` cannot be attached to a Button — the button's gesture swallowed the drag,
        // so nothing was ever handed to `dropDestination`. A plain view with a tap gesture keeps
        // click-to-select and drag-to-move both working.
        .help(module == nil ? "Drop a module here" : "Drag to another zone, or click to style")

        return Group {
            if let module {
                content.draggable(module.id)
            } else {
                content
            }
        }
    }

    private func inspector(_ module: OverlayModule) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack(spacing: 8) {
                Image(systemName: module.kind.symbol)
                Text(module.kind.title).font(.callout.weight(.medium))
                Spacer()
                Text(module.zone.title).font(.caption).foregroundStyle(.secondary)
            }

            if module.kind == .customText {
                TextField("Text", text: Binding(
                    get: { module.text },
                    set: { value in model.updateOverlayModule(module.id) { $0.text = value } }
                ))
                .textFieldStyle(.roundedBorder)
            }

            SliderRow(
                title: "Size",
                value: module.style.clampedFontSize,
                range: 9...96,
                step: 1,
                valueText: "\(Int(module.style.clampedFontSize)) pt",
                set: { value in model.updateOverlayModule(module.id) { $0.style.fontSize = value } }
            )
            SettingsPickerRow(title: "Weight") {
                Picker("Weight", selection: Binding(
                    get: { module.style.weight },
                    set: { value in model.updateOverlayModule(module.id) { $0.style.weight = value } }
                )) {
                    ForEach(OverlayFontWeight.allCases, id: \.self) { weight in
                        Text(weight.title).tag(weight)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 180)
            }
            SettingsPickerRow(title: "Zone") {
                Picker("Zone", selection: Binding(
                    get: { module.zone },
                    set: { value in model.moveOverlayModule(module.id, to: value) }
                )) {
                    ForEach(OverlayZone.allCases, id: \.self) { zone in
                        Text(zone.title).tag(zone)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 190)
            }
            HStack(spacing: 10) {
                Text("Colour")
                ColorPicker("Colour", selection: Binding(
                    get: { OverlayModuleView.color(module.style.colorHex) },
                    set: { color in
                        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
                        let hex = String(format: "#%02X%02X%02X",
                                         Int((ns.redComponent * 255).rounded()),
                                         Int((ns.greenComponent * 255).rounded()),
                                         Int((ns.blueComponent * 255).rounded()))
                        model.updateOverlayModule(module.id) { $0.style.colorHex = hex }
                    }
                ), supportsOpacity: false)
                .labelsHidden()
                TextField("#RRGGBB", text: Binding(
                    get: { module.style.colorHex },
                    set: { value in model.updateOverlayModule(module.id) { $0.style.colorHex = value } }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.caption.monospaced())
                .frame(width: 92)
                Spacer(minLength: 0)
            }
            SliderRow(
                title: "Shadow",
                value: module.style.clampedShadow,
                range: 0...1,
                step: 0.05,
                valueText: "\(Int((module.style.clampedShadow * 100).rounded()))%",
                set: { value in model.updateOverlayModule(module.id) { $0.style.shadowOpacity = value } }
            )
            SliderRow(
                title: "Margin",
                value: module.style.clampedMargin,
                range: 0...240,
                step: 4,
                valueText: "\(Int(module.style.clampedMargin)) pt",
                set: { value in model.updateOverlayModule(module.id) { $0.style.margin = value } }
            )
        }
    }
}

// MARK: - Rows

/// A label on the left and a control on the right — the same rhythm as the rest of the app.
private struct SettingsPickerRow<Control: View>: View {
    let title: String
    let control: Control

    init(title: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer(minLength: 8)
            control
        }
    }
}

/// A label, a slider and a value readout.
private struct SliderRow: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let valueText: String
    let set: (Double) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
            Slider(value: Binding(get: { value }, set: set), in: range, step: step)
            Text(valueText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
        }
    }
}

// MARK: - Card

/// One card on the Wallpaper page: the library's section heading, an optional note, the
/// caller's rows, then the note again as a footer when it reads better there.
private struct PaneCard<Content: View>: View {
    let title: String
    let note: String?
    let content: Content

    init(title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppSectionTitle(text: title)
            content
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(AppMetrics.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCardSurface(interactive: false)
    }
}

// MARK: - 4-Layer Depth Scenes Card

private struct DepthScenesCard: View {
    @ObservedObject var model: DesktopPictureModel

    private var activeIsCustom: Bool {
        model.depth.customPacks.contains(where: { $0.id == model.depth.activePackID })
    }

    var body: some View {
        PaneCard(
            title: "Depth scenes (4-layer)",
            note: "Base wallpaper → customizable Depth Clock → foreground subject cutout → companion HUD and pinned Music Dock. Turning this on turns Video and Still wallpaper off."
        ) {
            Toggle("Depth wallpaper & companion suite", isOn: Binding(
                get: { model.depth.isEnabled },
                set: { model.setDepthEnabled($0) }
            ))

            SettingsPickerRow(title: "Default scene") {
                Picker("Default scene", selection: Binding(
                    get: { model.depth.activePackID },
                    set: { model.setDepthPack($0) }
                )) {
                    ForEach(model.depthPacks) { pack in
                        Text(pack.isCustom ? "\(pack.name) (Custom)" : pack.name).tag(pack.id)
                    }
                }
                .labelsHidden()
            }

            if model.connectedDisplays.count > 1 {
                ForEach(model.connectedDisplays, id: \.uuid) { display in
                    SettingsPickerRow(title: display.name) {
                        Picker(display.name, selection: Binding(
                            get: { model.depth.displaySceneAssignments[display.uuid] ?? "__default__" },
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
                    }
                }
            }

            HStack(spacing: 8) {
                Button("Attach Custom Photo…") { model.importCustomDepthPhoto() }
                    .disabled(model.depthBusy)
                Button("Import 4-Phase Folder…") { model.importCustomDepthFolder() }
                    .disabled(model.depthBusy)
                if activeIsCustom {
                    Button("Custom Mask PNG…") { model.setCustomMaskOverride() }
                    Button("Remove", role: .destructive) { model.deleteActiveCustomPack() }
                }
                Spacer(minLength: 0)
            }

            if !model.depthMessage.isEmpty {
                Text(model.depthMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            // Time-of-day scheduler / manual scrubber
            SettingsPickerRow(title: "Time of day") {
                Picker("Time of day", selection: Binding(
                    get: { model.depth.phaseOverride?.rawValue ?? "auto" },
                    set: { raw in
                        model.updateDepth({
                            $0.phaseOverride = raw == "auto" ? nil : DepthPhaseKind(rawValue: raw)
                            if raw != "auto" { $0.scrubberMinutes = nil }
                        }, animated: true)
                    }
                )) {
                    Text("Auto Live").tag("auto")
                    ForEach(DepthPhaseKind.allCases) { phase in
                        Text(phase.title).tag(phase.rawValue)
                    }
                }
                .labelsHidden()
            }

            HStack(spacing: 12) {
                Toggle("Preview time scrubber", isOn: Binding(
                    get: { model.depth.scrubberMinutes != nil },
                    set: { on in
                        model.updateDepth({
                            $0.scrubberMinutes = on ? 9 * 60 + 19 : nil
                            if on { $0.phaseOverride = nil }
                        }, animated: true)
                    }
                ))
                if let minutes = model.depth.scrubberMinutes {
                    Slider(
                        value: Binding(
                            get: { Double(minutes) },
                            set: { val in
                                model.updateDepth({
                                    $0.phaseOverride = nil
                                    $0.scrubberMinutes = Int(val.rounded())
                                }, animated: false)
                            }
                        ),
                        in: 0...1439,
                        step: 15
                    )
                    Text(String(format: "%02d:%02d", minutes / 60, minutes % 60))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 48, alignment: .trailing)
                }
            }

            Divider()

            // Depth Clock inspector
            SettingsPickerRow(title: "Clock font") {
                Picker("Clock font", selection: Binding(
                    get: { model.depth.clockStyle.fontFamily },
                    set: { font in model.updateDepth { $0.clockStyle.fontFamily = font } }
                )) {
                    ForEach(DepthClockFont.allCases) { font in
                        Text(font.title).tag(font)
                    }
                }
                .labelsHidden()
            }

            SliderRow(
                title: "Clock size",
                value: model.depth.clockStyle.fontSizeVw,
                range: 12...32,
                step: 1,
                valueText: "\(Int(model.depth.clockStyle.fontSizeVw)) vw"
            ) { val in
                model.updateDepth { $0.clockStyle.fontSizeVw = val }
            }

            SliderRow(
                title: "Clock opacity",
                value: model.depth.clockStyle.opacity * 100,
                range: 20...100,
                step: 2,
                valueText: "\(Int((model.depth.clockStyle.opacity * 100).rounded()))%"
            ) { val in
                model.updateDepth { $0.clockStyle.opacity = val / 100.0 }
            }

            SliderRow(
                title: "Clock vertical offset",
                value: model.depth.clockStyle.offsetYPercent,
                range: -25...25,
                step: 1,
                valueText: "\(Int(model.depth.clockStyle.offsetYPercent))%"
            ) { val in
                model.updateDepth { $0.clockStyle.offsetYPercent = val }
            }

            HStack(spacing: 16) {
                Toggle("Depth mask occlusion", isOn: Binding(
                    get: { model.depth.clockStyle.depthOcclusionEnabled },
                    set: { on in model.updateDepth { $0.clockStyle.depthOcclusionEnabled = on } }
                ))
                Toggle("Auto sky tint", isOn: Binding(
                    get: { model.depth.clockStyle.autoTint },
                    set: { on in model.updateDepth { $0.clockStyle.autoTint = on } }
                ))
                Toggle("24-hour", isOn: Binding(
                    get: { model.depth.clockStyle.use24Hour },
                    set: { on in model.updateDepth { $0.clockStyle.use24Hour = on } }
                ))
            }

            Divider()

            // Companion suite & pinned Music Dock
            HStack(spacing: 14) {
                Toggle("Top-center weather/date", isOn: Binding(
                    get: { model.depth.companions.showTopCenterPill },
                    set: { on in model.updateDepth { $0.companions.showTopCenterPill = on } }
                ))
                Toggle("Battery bar", isOn: Binding(
                    get: { model.depth.companions.showBatteryWidget },
                    set: { on in model.updateDepth { $0.companions.showBatteryWidget = on } }
                ))
                Toggle("Monthly calendar", isOn: Binding(
                    get: { model.depth.companions.showCalendarWidget },
                    set: { on in model.updateDepth { $0.companions.showCalendarWidget = on } }
                ))
            }

            HStack(spacing: 14) {
                Toggle("Music dock", isOn: Binding(
                    get: { model.depth.companions.showMusicDock },
                    set: { on in model.updateDepth { $0.companions.showMusicDock = on } }
                ))
                Toggle("Pin to bottom-center", isOn: Binding(
                    get: { model.depth.companions.musicDockPinnedToReference },
                    set: { on in model.updateDepth { $0.companions.musicDockPinnedToReference = on } }
                ))
                Toggle("Preview when idle", isOn: Binding(
                    get: { model.depth.companions.previewMusicDockWhenIdle },
                    set: { on in model.updateDepth { $0.companions.previewMusicDockWhenIdle = on } }
                ))
            }

            SettingsPickerRow(title: "Music dock theme") {
                Picker("Music dock theme", selection: Binding(
                    get: { model.depth.companions.musicDockTheme },
                    set: { theme in model.updateDepth { $0.companions.musicDockTheme = theme } }
                )) {
                    ForEach(MusicDockTheme.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
                .labelsHidden()
            }

            SettingsPickerRow(title: "When nothing is playing") {
                Picker("When nothing is playing", selection: Binding(
                    get: { model.depth.companions.musicDockIdleBehavior },
                    set: { behavior in model.updateDepth { $0.companions.musicDockIdleBehavior = behavior } }
                )) {
                    ForEach(MusicDockIdleBehavior.allCases) { behavior in
                        Text(behavior.title).tag(behavior)
                    }
                }
                .labelsHidden()
            }

            SettingsPickerRow(title: "Companion displays") {
                Picker("Companion displays", selection: Binding(
                    get: { model.depth.companions.displayPolicy },
                    set: { policy in model.updateDepth { $0.companions.displayPolicy = policy } }
                )) {
                    ForEach(CompanionDisplayPolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
                .labelsHidden()
            }
        }
    }
}
