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

    // Live video
    @Published private(set) var video: DesktopVideoSettings
    @Published private(set) var videoCount = 0
    @Published private(set) var videoStatus = ""
    @Published private(set) var videoPaused = false
    @Published private(set) var pauseReasons: [PauseReason] = []
    @Published private(set) var videoCoverage: Double = 0
    @Published private(set) var isOverriding = false
    @Published private(set) var videoMessage = ""

    private let host: HostApp
    private var videoObserver: NSObjectProtocol?

    init(host: HostApp) {
        self.host = host
        mode = host.wallpaper.settings.mode
        folder = host.wallpaper.settings.folderPath ?? ""
        summary = ""
        lockScreenEnabled = host.lockScreen.settings.enabled
        lockScreenDetail = host.lockScreen.settings.detail
        video = host.videoWallpaper.settings
        refresh()
        refreshVideo()
        videoObserver = NotificationCenter.default.addObserver(
            forName: VideoWallpaperController.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshVideo() }
        }
    }

    deinit {
        if let videoObserver { NotificationCenter.default.removeObserver(videoObserver) }
    }

    // MARK: Still scenes

    func setMode(_ mode: WallpaperMode) {
        if mode.isActive, host.videoWallpaper.isEnabled {
            host.videoWallpaper.setEnabled(false)
        }
        host.wallpaper.setMode(mode)
        refresh()
        refreshVideo()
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

    func refresh() {
        let settings = host.wallpaper.settings
        mode = settings.mode
        folder = settings.folderPath ?? ""
        lockScreenEnabled = host.lockScreen.settings.enabled
        lockScreenDetail = host.lockScreen.settings.detail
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
    }

    func setVideoEnabled(_ enabled: Bool) {
        if enabled {
            // One engine at a time: the still picture and the video both own the desktop.
            host.wallpaper.setMode(.off)
            refresh()
        }
        host.videoWallpaper.setEnabled(enabled)
        refreshVideo()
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
            updateVideo { settings in
                settings.playlist = videos
                settings.cataloguePath = url.path
            }
            videoMessage = "Imported \(videos.count) scene(s) from \(url.lastPathComponent)."
        } catch {
            videoMessage = error.localizedDescription
        }
    }

    func clearCatalogue() {
        updateVideo { settings in
            settings.playlist = []
            settings.cataloguePath = nil
        }
        videoMessage = ""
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
                    videoCard
                    playbackCard
                    guardsCard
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
            note: "macOS has no third-party lock-screen widget API, so this is drawn over the lock window. It stays hidden when you are not on this Mac, during Fast User Switching, and before login."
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
