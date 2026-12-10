import AppKit
import SwiftUI
import WijetiCore

/// Unified Home Command Center: renders Desktop, Lock Screen, and Multi-Display stages inside
/// a proportional true-aspect Virtual Screen Bezel paired with the 3-column Bento Telemetry row.
struct HomeCommandCenterView: View {
    enum HeroSurface: String, CaseIterable, Identifiable {
        case desktop = "Desktop"
        case lockScreen = "Lock Screen"
        case displays = "Displays"
        case moodboard = "Moodboard"
        var id: String { rawValue }
    }

    @ObservedObject var model: WidgetLibraryModel
    @ObservedObject var desktop: DesktopPictureModel
    @ObservedObject var lockStudio: LockScreenStudioModel
    @ObservedObject var probe: PermissionProbe
    let bridge: BridgeHost
    /// The shared display monitor: the same object the Displays stage and the Lock Studio read, so
    /// a monitor selected anywhere is the one every preview describes.
    @ObservedObject var topology: ScreenTopologyMonitor
    let onNavigate: (WidgetLibraryModel.StudioSection) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var heroSurface: HeroSurface = .desktop
    @State private var editingCanvas = false
    @State private var selectedCanvasWidgetID: String?
    @State private var peerStatus: BridgePeerStatus = .notInstalled
    @State private var delegatedSurfaces: [BridgeSurface] = []
    @State private var showingLockReveal = false

    private var isDark: Bool { colorScheme == .dark }

    private var takeoverAssessment: TakeoverAssessment {
        TakeoverAssessment(peerStatus: peerStatus, delegatedSurfaces: delegatedSurfaces)
    }

    private var activeEngineTitle: String {
        if desktop.vinyl.isEnabled { return "Vinyl Turntable" }
        if desktop.depth.hasActiveDisplays { return "4-Layer Depth" }
        if desktop.video.isEnabled { return "Live Video" }
        if desktop.mode.isActive { return "Time-of-Day Still" }
        return "System Wallpaper"
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    heroStageCard
                        .id("home-hero-top")
                    telemetryBentoRow
                    HomeSystemSettingsSection(
                        model: model,
                        prefs: model.preferencesModel,
                        desktop: desktop,
                        probe: probe,
                        sources: model.dataSourceSettings,
                        takeoverAssessment: takeoverAssessment,
                        onNavigate: onNavigate
                    )
                    .id("home-system-settings")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .onAppear {
                probe.refresh()
                refreshBridge()
                topology.refresh()
                model.preferencesModel.reload()
                if model.selectedSection == .settings {
                    DispatchQueue.main.async {
                        scrollProxy.scrollTo("home-system-settings", anchor: .top)
                    }
                }
            }
            .onChange(of: model.settingsFocusRequestID) { _, _ in
                withAnimation(.easeInOut(duration: 0.25)) {
                    scrollProxy.scrollTo("home-system-settings", anchor: .top)
                }
            }
            .onChange(of: model.homeScrollToTopRequestID) { _, _ in
                withAnimation(.easeInOut(duration: 0.25)) {
                    scrollProxy.scrollTo("home-hero-top", anchor: .top)
                }
            }
        }
        .background(AppColor.bentoCanvas(isDark: isDark))
    }

    private func refreshBridge() {
        peerStatus = bridge.katiKatiStatus()
        delegatedSurfaces = bridge.katiKatiState?.delegatedSurfaces ?? []
    }

    // MARK: - Hero Stage

    private var heroStageCard: some View {
        let screenSize = topology.activeLogicalSize
        let currentPhase = desktop.activeDepthPhase()?.phase.title ?? "Day"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Picker("Hero surface", selection: $heroSurface) {
                    ForEach(HeroSurface.allCases) { surface in
                        Text(surface.rawValue).tag(surface)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 315)

                Spacer(minLength: 8)

                AppStatusBadge(
                    text: "\(Int(screenSize.width))×\(Int(screenSize.height))",
                    tone: .neutral,
                    symbol: "display"
                )
                AppStatusBadge(
                    text: activeEngineTitle,
                    tone: (desktop.depth.isEnabled || desktop.video.isEnabled || desktop.vinyl.isEnabled)
                        ? .positive : .neutral,
                    symbol: desktop.vinyl.isEnabled
                        ? "record.circle.fill"
                        : (desktop.depth.isEnabled ? "square.stack.3d.up.fill" : "sparkles")
                )
                HeroCoverageBadge(
                    telemetry: desktop.videoTelemetry,
                    phase: currentPhase,
                    formattedTime: formattedHeroTime
                )
            }

            heroPreviewCanvas(logicalSize: screenSize)
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(AppColor.bentoHairlineStrong(isDark: isDark), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(desktop.activeDepthPack()?.name ?? "Desktop Composition")
                            .font(.subheadline.weight(.semibold))
                        Text("\(desktop.activeDepthPhase()?.phase.title ?? "Day") phase · \(model.installed.count) widget(s) · \(lockStudio.settings.widgets.count) lock card(s)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    BentoActionButton(
                        title: desktop.depth.isEnabled ? "Apply Scene" : "Enable Depth",
                        prominent: true
                    ) {
                        if desktop.depth.hasActiveDisplays {
                            if let active = model.scenePresets.first(where: { $0.id == model.activeScenePresetID }) {
                                model.applyScenePreset(active.id)
                            } else {
                                desktop.updateDepth { _ in }
                            }
                        } else {
                            desktop.setDepthEnabled(true)
                        }
                    }

                    if heroSurface == .desktop {
                        BentoActionButton(
                            title: editingCanvas ? "Done Canvas" : "Edit Canvas",
                            symbol: editingCanvas ? "checkmark.circle.fill" : "arrow.up.and.down.and.arrow.left.and.right",
                            prominent: editingCanvas
                        ) {
                            editingCanvas.toggle()
                        }
                    }

                    BentoActionButton(title: "Add Widget", symbol: "plus") {
                        model.showAddWidgetSheet = true
                    }

                    BentoActionButton(title: "Customize Layers", symbol: "slider.horizontal.3") {
                        model.inspectorTab = .clock
                        model.inspectorVisible = true
                    }
                }

                sceneSwitcherStrip
            }
        }
        .padding(13)
        .bentoCardSurface()
        .sheet(isPresented: $showingLockReveal) {
            let phase = desktop.activeDepthPhase()
            LockToDesktopPreviewSheet(
                sceneImage: phase.flatMap { desktop.resolveDepthAssetURL($0.baseUrl) }
                    .flatMap { ThumbnailCache.shared.cachedOrSyncDownscaled(url: $0, maxPixelSize: 1200) },
                clockStyle: desktop.depth.clockStyle,
                clockTint: phase?.clockTint,
                snapshot: lockStudio.snapshot,
                widgets: lockStudio.settings.widgets,
                layout: lockStudio.settings.layout,
                cardStyle: lockStudio.settings.cardStyle,
                cardStyles: lockStudio.settings.cardStyles,
                displaySize: topology.activeLogicalSize,
                onClose: { showingLockReveal = false }
            )
        }
    }

    @ViewBuilder
    private func heroPreviewCanvas(logicalSize: CGSize) -> some View {
        switch heroSurface {
        case .desktop:
            if desktop.vinyl.isEnabled {
                VinylStageView(
                    config: desktop.vinyl.scene,
                    track: desktop.vinylTrack,
                    artwork: desktop.vinylArtwork,
                    sampledAt: desktop.vinylSampledAt,
                    animating: false
                )
                .frame(width: logicalSize.width, height: logicalSize.height)
                .clipShape(Rectangle())
            } else {
            DesktopVirtualScreenView(
                logicalSize: logicalSize,
                desktop: desktop,
                installedCount: model.installed.count,
                calmDesktop: model.calmDesktop,
                formattedTime: formattedHeroTime,
                canvasWidgets: model.canvasWidgetItems(for: logicalSize),
                editingCanvas: editingCanvas,
                selectedCanvasWidgetID: selectedCanvasWidgetID,
                onMoveCanvasWidget: { id, rect in
                    var geom = model.geometry(for: id) ?? WidgetGeometry(frame: rect)
                    geom.x = rect.minX
                    geom.y = rect.minY
                    geom.width = rect.width
                    geom.height = rect.height
                    model.applyGeometry(geom, for: id)
                },
                onSelectCanvasWidget: { id in
                    selectedCanvasWidgetID = id
                    model.selectInstalledWidgetForInspection(id)
                },
                onSelectLayer: { tab in
                    model.inspectorTab = tab
                    model.inspectorVisible = true
                }
            )
            }
        case .lockScreen:
            LockScreenVirtualScreenView(
                logicalSize: logicalSize,
                desktop: desktop,
                lockStudio: lockStudio,
                formattedTime: formattedHeroTime
            )
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 8) {
                    Button(lockStudio.livePreviewActive ? "Previewing…" : "Preview 15s on Screen") {
                        lockStudio.previewOnScreen()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(lockStudio.livePreviewActive)

                    Button("Lock → Desktop") {
                        showingLockReveal = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Play the unlock reveal: the same picture, with Wijeti's layers settling into place.")

                    Button("Open Lock Studio") {
                        onNavigate(.lockScreen)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(12)
            }
        case .displays:
            DisplaysTopologyStageView(topology: topology, desktop: desktop)
        case .moodboard:
            moodboard
        }
    }

    private var moodboard: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 10) {
                ForEach(model.scenePresets) { preset in
                    VStack(alignment: .leading, spacing: 6) {
                        let pack = desktop.depthPacks.first { $0.id == preset.packId }
                        let imagePath = pack?.phases.first { $0.phase.rawValue == preset.phaseMode }?.baseUrl
                            ?? pack?.phases.first?.baseUrl
                        let url = imagePath.flatMap(desktop.resolveDepthAssetURL)
                        if url != nil {
                            CachedThumbnailView(url: url, maxPixelSize: 360) {
                                AppColor.bentoElevated(isDark: true)
                            }
                            .frame(height: 75)
                            .frame(maxWidth: .infinity)
                            .clipped()
                            .accessibilityHidden(true)
                        }
                        Text(preset.name).font(.caption.weight(.semibold))
                        Menu("Apply Scene") {
                            Button("Whole Mac") { model.applyScenePreset(preset.id) }
                            ForEach(desktop.connectedDisplays, id: \.uuid) { display in
                                Button(display.name) { model.applyScenePreset(preset, to: display.uuid) }
                                    .disabled(desktop.depth.arrangement != .independent)
                            }
                        }
                    }
                }
            }
            if desktop.depth.arrangement != .independent {
                Text("Choose Independent in Displays to apply a scene to one monitor.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
    }

    private var sceneSwitcherStrip: some View {
        HStack(spacing: 8) {
            ForEach(model.scenePresets.prefix(4)) { preset in
                let active = model.activeScenePresetID == preset.id
                let pack = desktop.depthPacks.first { $0.id == preset.packId } ?? desktop.depthPacks.first
                let thumbPath = pack?.phases.first { $0.phase.rawValue == preset.phaseMode }?.baseUrl ?? pack?.phases.first?.baseUrl
                let thumbURL = thumbPath.flatMap { desktop.resolveDepthAssetURL($0) }
                Button {
                    model.applyScenePreset(preset.id)
                } label: {
                    HStack(spacing: 8) {
                        CachedThumbnailView(url: thumbURL, maxPixelSize: 160) {
                            Color(wijetiHex: preset.swatchHex, fallback: AppColor.skyAccent)
                        }
                        .frame(width: 34, height: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                        VStack(alignment: .leading, spacing: 1) {
                            Text(preset.name)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Text("\(preset.phaseMode.capitalized)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(active ? AppColor.skyAccent.opacity(isDark ? 0.16 : 0.12) : AppColor.bentoPill(isDark: isDark))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(active ? AppColor.skyAccent : AppColor.bentoHairline(isDark: isDark), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var formattedHeroTime: String {
        desktop.depth.scrubberMinutes.map {
            DepthWallpaperSettings.formattedClockTime(minutes: $0, use24Hour: desktop.depth.clockStyle.use24Hour)
        } ?? "9:19"
    }

    // MARK: - Bottom 3-Column Bento Telemetry Row

    private var telemetryBentoRow: some View {
        HStack(alignment: .top, spacing: 12) {
            guardsCard
            solarCard
            layersAndKatiKatiCard
        }
    }

    private var guardsCard: some View {
        HomeGuardsCard(desktop: desktop, telemetry: desktop.videoTelemetry)
    }

    private var solarCard: some View {
        let phase = desktop.activeDepthPhase()?.phase ?? desktop.depth.phaseOverride ?? .day
        let mins = desktop.depth.scrubberMinutes ?? 559
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Time & Solar Schedule", systemImage: "sun.horizon.fill")
                    .font(.callout.weight(.semibold))
                Spacer()
                Text(DepthWallpaperSettings.formattedClockTime(minutes: mins, use24Hour: true))
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(AppColor.skyAccent)
            }

            Canvas { context, size in
                let start = CGPoint(x: 10, y: size.height - 8)
                let end = CGPoint(x: size.width - 10, y: size.height - 8)
                let control = CGPoint(x: size.width / 2, y: -6)

                var baseline = Path()
                baseline.move(to: start)
                baseline.addLine(to: end)
                context.stroke(baseline, with: .color(.primary.opacity(isDark ? 0.14 : 0.12)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                var arc = Path()
                arc.move(to: start)
                arc.addQuadCurve(to: end, control: control)
                context.stroke(arc, with: .color(AppColor.skyAccent.opacity(0.75)), lineWidth: 2.2)

                let t = CGFloat(min(max(Double(mins - 300) / 960.0, 0), 1))
                let sunX = (1 - t) * (1 - t) * start.x + 2 * (1 - t) * t * control.x + t * t * end.x
                let sunY = (1 - t) * (1 - t) * start.y + 2 * (1 - t) * t * control.y + t * t * end.y
                let sunRect = CGRect(x: sunX - 5, y: sunY - 5, width: 10, height: 10)
                context.fill(Path(ellipseIn: sunRect), with: .color(.yellow))
            }
            .frame(height: 44)

            Slider(
                value: Binding(
                    get: { Double(desktop.depth.scrubberMinutes ?? 559) },
                    set: { val in
                        let m = Int(val.rounded())
                        let h = m / 60
                        let nextPhase: DepthPhaseKind = (h >= 20 || h < 5) ? .night : (h >= 17 ? .sunset : (h >= 8 ? .day : .sunrise))
                        desktop.updateDepth {
                            $0.scrubberMinutes = m
                            $0.phaseOverride = nextPhase
                        }
                    }
                ),
                in: 0...1439
            )
            .controlSize(.small)

            Picker("Phase", selection: Binding(
                get: { desktop.depth.phaseOverride?.rawValue ?? "auto" },
                set: { raw in
                    let jump: [String: Int] = ["sunrise": 360, "day": 559, "sunset": 1110, "night": 1380]
                    desktop.updateDepth({
                        $0.phaseOverride = raw == "auto" ? nil : DepthPhaseKind(rawValue: raw)
                        if let j = jump[raw] { $0.scrubberMinutes = j }
                    }, animated: true)
                }
            )) {
                Text("Auto").tag("auto")
                Text("Rise").tag("sunrise")
                Text("Day").tag("day")
                Text("Set").tag("sunset")
                Text("Night").tag("night")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)

            HStack {
                Text("Smart Contrast")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(desktop.depth.clockStyle.autoTint ? "Auto Sky · \(phase.defaultClockTint)" : "Custom Color")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppColor.mintText(isDark: isDark))
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
        .bentoCardSurface()
    }

    private var layersAndKatiKatiCard: some View {
        let sortedInstalled = model.installed.sorted { ($0.visible ? 0 : 1, $0.title) < ($1.visible ? 0 : 1, $1.title) }
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("Active Layers & KatiKati", systemImage: "square.3.layers.3d")
                    .font(.callout.weight(.semibold))
                Spacer()
                BentoActionButton(title: "Add", symbol: "plus") {
                    model.showAddWidgetSheet = true
                }
                Button("Bridge") { onNavigate(.katikatiBridge) }
                    .controlSize(.small)
                    .buttonStyle(.borderless)
            }

            layerRow("L3", "Widgets (\(model.installed.count)) & Music Dock",
                     visible: desktop.depth.companions.showMusicDock,
                     tab: .dock) {
                desktop.updateDepth { $0.companions.showMusicDock.toggle() }
            }
            layerRow("L2", "Foreground Subject Mask",
                     visible: desktop.depth.clockStyle.depthOcclusionEnabled,
                     tab: .clock) {
                desktop.updateDepth { $0.clockStyle.depthOcclusionEnabled.toggle() }
            }
            layerRow("L1", "Oversized 9:19 Depth Clock",
                     visible: desktop.depth.clockStyle.opacity > 0.25,
                     tab: .clock) {
                desktop.updateDepth { $0.clockStyle.opacity = $0.clockStyle.opacity > 0.25 ? 0.20 : 0.52 }
            }

            if !sortedInstalled.isEmpty {
                Divider()
                ForEach(sortedInstalled.prefix(2)) { widget in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(widget.visible ? AppTone.positive.color : .secondary.opacity(0.4))
                            .frame(width: 6, height: 6)
                        Text(WidgetTitleFormatter.displayTitle(id: widget.id, filePath: widget.folder))
                            .font(.caption)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button {
                            model.setVisible(!widget.visible, for: widget.id)
                        } label: {
                            Image(systemName: widget.visible ? "eye" : "eye.slash")
                                .font(.caption)
                                .foregroundStyle(widget.visible ? AppColor.skyText(isDark: isDark) : .secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        model.selectInstalledWidgetForInspection(widget.id)
                    }
                }
            }

            Divider()

            HStack {
                Text("KatiKati: \(peerStatusLabel) · \(delegatedSurfaces.count)/4 delegated")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Manage") { onNavigate(.katikatiBridge) }
                    .controlSize(.small)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
        .bentoCardSurface()
    }

    private var peerStatusLabel: String {
        switch peerStatus {
        case .running: return "Running"
        case .stopped: return "Stopped"
        case .notInstalled: return "Not installed"
        }
    }

    private func layerRow(
        _ tag: String,
        _ title: String,
        visible: Bool,
        tab: WidgetLibraryModel.StudioInspectorTab,
        toggle: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 7) {
            Text(tag)
                .font(.caption2.monospaced().weight(.semibold))
                .foregroundStyle(AppColor.skyAccent)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(AppColor.skyAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
            Text(title)
                .font(.caption)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(action: toggle) {
                Image(systemName: visible ? "eye" : "eye.slash")
                    .font(.caption)
                    .foregroundStyle(visible ? AppColor.skyAccent : .secondary)
            }
            .buttonStyle(.plain)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.inspectorTab = tab
            model.inspectorVisible = true
        }
    }
}

private struct HeroCoverageBadge: View {
    @ObservedObject var telemetry: DesktopVideoTelemetry
    let phase: String
    let formattedTime: String

    var body: some View {
        AppStatusBadge(
            text: "\(Int((telemetry.videoCoverage * 100).rounded()))% · \(phase) \(formattedTime)",
            tone: telemetry.videoPaused ? .warning : .accent
        )
    }
}

private struct HomeGuardsCard: View {
    @ObservedObject var desktop: DesktopPictureModel
    @ObservedObject var telemetry: DesktopVideoTelemetry

    var body: some View {
        let cov = min(max(telemetry.videoCoverage, 0), 1)
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Engine & Power Guards", systemImage: "shield.lefthalf.filled")
                    .font(.callout.weight(.semibold))
                Spacer()
                Button(telemetry.isOverriding ? "Override On" : "Play Anyway") {
                    desktop.primaryPlaybackAction()
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .tint(telemetry.isOverriding ? AppColor.mintAccent : nil)
            }

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.08), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: cov)
                        .stroke(telemetry.videoPaused ? AppTone.warning.color : AppColor.skyAccent,
                                style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int((cov * 100).rounded()))%")
                        .font(.callout.weight(.bold).monospacedDigit())
                }
                .frame(width: 54, height: 54)

                VStack(alignment: .leading, spacing: 3) {
                    Text(telemetry.videoPaused ? "Paused" : "Ready / Playing")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(telemetry.videoPaused ? AppTone.warning.color : AppTone.positive.color)
                    Text(telemetry.pauseReasons.isEmpty
                         ? "All hardware & window guards clear"
                         : telemetry.pauseReasons.map(\.title).joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            HStack(spacing: 5) {
                AppStatusBadge(text: "Battery", tone: desktop.video.guards.pauseOnBattery ? .accent : .neutral)
                AppStatusBadge(text: "Thermal", tone: desktop.video.guards.pauseUnderThermalPressure ? .accent : .neutral)
                AppStatusBadge(text: "Camera", tone: desktop.video.guards.pauseWhileCameraInUse ? .accent : .neutral)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
        .bentoCardSurface()
    }
}

// MARK: - System & Settings Bento Section on Home

private enum HomeSettingsFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case general = "General"
    case menuBar = "Menu Bar"
    case automation = "Automation"
    case placementAndGuards = "Placement & Guards"
    case permissionsAndData = "Permissions & Data"
    case engineAndDev = "Engine & Dev"

    var id: String { rawValue }
}

private struct HomeSystemSettingsSection: View {
    @ObservedObject var model: WidgetLibraryModel
    @ObservedObject var prefs: PreferencesModel
    @ObservedObject var desktop: DesktopPictureModel
    @ObservedObject var probe: PermissionProbe
    @ObservedObject var sources: DataSourceSettings
    @ObservedObject private var updates = UpdateController.shared
    let takeoverAssessment: TakeoverAssessment
    let onNavigate: (WidgetLibraryModel.StudioSection) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedFilter: HomeSettingsFilter = .all
    @State private var showAllPermissions = false
    @State private var permissionQuery = ""
    @State private var staleStatusMessage = ""

    private var isDark: Bool { colorScheme == .dark }

    private var locationStatus: PermissionStatus {
        guard let spec = PermissionCatalog.spec(id: "location") else { return .unknown }
        return probe.status(for: spec)
    }

    private func showsCard(_ category: HomeSettingsFilter) -> Bool {
        selectedFilter == .all || selectedFilter == category
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AppSectionTitle(
                    text: WijetiL10n.localized(.homeSystemSettingsTitle),
                    accent: AppColor.skyAccent
                )
                ScrollView(.horizontal, showsIndicators: false) {
                    BentoPillPicker(
                        options: HomeSettingsFilter.allCases,
                        selection: $selectedFilter,
                        label: \.rawValue
                    )
                }
                Spacer(minLength: 4)
                Text("⌘,")
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(model.selectedSection == .settings ? AppColor.skyText(isDark: isDark) : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(model.selectedSection == .settings ? AppColor.skyAccent.opacity(0.18) : AppColor.bentoPill(isDark: isDark)))
                    .overlay(Capsule().strokeBorder(model.selectedSection == .settings ? AppColor.skyAccent : AppColor.bentoHairline(isDark: isDark), lineWidth: 1))
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(minimum: 280), spacing: 12, alignment: .top),
                    GridItem(.flexible(minimum: 280), spacing: 12, alignment: .top),
                ],
                spacing: 12
            ) {
                if showsCard(.general) {
                    generalAndUpdatesCard
                }
                if showsCard(.menuBar) {
                    menuBarCard
                }
                if showsCard(.automation) {
                    AutomationSettingsCard(settingsDirectory: model.settingsDirectoryURL)
                }
                if showsCard(.placementAndGuards) {
                    placementAndGuardsCard
                }
                if showsCard(.permissionsAndData) {
                    permissionsReadinessCard
                    weatherAndDataSourcesCard
                }
                if showsCard(.engineAndDev) {
                    storageAndEngineCard
                    developerAndShellCard
                }
            }
        }
        .padding(.top, 2)
        .task { await fillOpenMeteoIfPossible() }
        .onChange(of: locationStatus) { _, status in
            guard status == .granted else { return }
            Task { await fillOpenMeteoIfPossible() }
        }
    }

    private func fillOpenMeteoIfPossible() async {
        guard !sources.hasOpenMeteoLocation, locationStatus == .granted else { return }
        if await sources.useCurrentLocation() {
            sources.lastAction = WijetiL10n.localized(.permissionsLocationSetTo)
        }
    }

    // MARK: 1. General & Updates

    private var generalAndUpdatesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("General & Updates", systemImage: "gearshape.2.fill")
                    .font(.callout.weight(.semibold))
                Spacer()
                AppStatusBadge(text: updates.versionDescription, tone: .neutral)
            }

            BentoToggleRow(
                title: "Launch at login",
                subtitle: "Start Wijeti silently in your menu bar",
                isOn: Binding(
                    get: { prefs.launchAtLogin },
                    set: { prefs.setLaunchAtLogin($0) }
                )
            )

            BentoToggleRow(
                title: "Check for updates automatically",
                subtitle: updates.isAvailable
                    ? "Checks in the background and asks before installing"
                    : "Automatic updates require the packaged app",
                isOn: Binding(
                    get: { updates.automaticallyChecks },
                    set: { updates.automaticallyChecks = $0 }
                ),
                disabled: !updates.isAvailable
            )

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                BentoActionButton(title: "Check Now", symbol: "arrow.down.circle") {
                    updates.checkForUpdates()
                }
                .disabled(!updates.canCheckForUpdates)

                BentoActionButton(title: "Welcome Tour", symbol: "sparkles") {
                    model.showOnboarding()
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bentoCardSurface()
    }

    // MARK: 2. Menu Bar

    private func menuBarModeTitle(_ mode: MenuBarDisplayMode) -> String {
        switch mode {
        case .adaptive: return WijetiL10n.localized(.menuBarModeAuto)
        case .phasePulse: return WijetiL10n.localized(.menuBarModePhase)
        case .weatherGlance: return WijetiL10n.localized(.menuBarModeWeather)
        case .nowPlaying: return WijetiL10n.localized(.menuBarModeMusic)
        case .minimal: return WijetiL10n.localized(.menuBarModeMinimal)
        }
    }

    private func menuBarUnitTitle(_ unit: MenuBarTemperatureUnit) -> String {
        switch unit {
        case .matchWidgets: return WijetiL10n.localized(.menuBarUnitsMatch)
        case .celsius: return WijetiL10n.localized(.menuBarUnitsCelsius)
        case .fahrenheit: return WijetiL10n.localized(.menuBarUnitsFahrenheit)
        }
    }

    private var menuBarPreviewInput: MenuBarStatusInput {
        let usesFahrenheit = model.menuBarTemperatureUnit.usesFahrenheit(
            widgetValue: sources.units == .imperial
        )
        switch model.menuBarDisplayMode {
        case .adaptive:
            return MenuBarStatusInput(
                mode: .adaptive, phase: .sunset, engine: .depth,
                temperatureCelsius: 24, usesFahrenheit: usesFahrenheit,
                trackTitle: "Midnight City", isTrackPlaying: true
            )
        case .phasePulse:
            return MenuBarStatusInput(
                mode: .phasePulse, phase: .sunset, engine: .depth,
                usesFahrenheit: usesFahrenheit
            )
        case .weatherGlance:
            return MenuBarStatusInput(
                mode: .weatherGlance, phase: .sunset, engine: .depth,
                temperatureCelsius: 24, usesFahrenheit: usesFahrenheit
            )
        case .nowPlaying:
            return MenuBarStatusInput(
                mode: .nowPlaying, phase: .sunset, engine: .depth,
                temperatureCelsius: 24, usesFahrenheit: usesFahrenheit,
                trackTitle: "Midnight City", isTrackPlaying: true
            )
        case .minimal:
            return MenuBarStatusInput(mode: .minimal, phase: .sunset, engine: .depth)
        }
    }

    /// A small gradient cover so the artwork switch has something to show before a track plays.
    private var menuBarSampleArtwork: NSImage {
        let image = NSImage(size: NSSize(width: 32, height: 32))
        image.lockFocus()
        let gradient = NSGradient(colors: [
            NSColor(srgbRed: 0.22, green: 0.45, blue: 0.86, alpha: 1),
            NSColor(srgbRed: 0.87, green: 0.35, blue: 0.55, alpha: 1),
        ])
        gradient?.draw(in: NSRect(x: 0, y: 0, width: 32, height: 32), angle: 45)
        image.unlockFocus()
        return image
    }

    private var menuBarCard: some View {
        let input = menuBarPreviewInput
        let content = MenuBarStatusFormatter.adaptiveContent(for: input)
        let showsArtwork = model.menuBarShowsArtwork && content.isMusic
        let previewImage = MenuBarStatusIcon.image(
            symbolName: MenuBarStatusFormatter.symbolName(for: input),
            tone: MenuBarStatusFormatter.dotTone(input),
            artwork: showsArtwork ? menuBarSampleArtwork : nil
        )
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(WijetiL10n.localized(.homeMenuBarTitle), systemImage: "menubar.rectangle")
                    .font(.callout.weight(.semibold))
                Spacer()
                AppStatusBadge(
                    text: menuBarModeTitle(model.menuBarDisplayMode),
                    tone: .neutral
                )
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(WijetiL10n.localized(.menuBarPreview).uppercased())
                    .font(.system(size: 8.5, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.tertiary)
                HStack(spacing: 5) {
                    Image(nsImage: previewImage)
                        .resizable()
                        .frame(width: 18, height: 18)
                    if let title = MenuBarStatusFormatter.title(for: input) {
                        Text(title)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(AppColor.bentoElevated(isDark: isDark))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1)
                )
            }

            HStack(spacing: 8) {
                Text(WijetiL10n.localized(.menuBarStatusStyle))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Picker("", selection: Binding(
                    get: { model.menuBarDisplayMode },
                    set: { model.setMenuBarDisplayMode($0) }
                )) {
                    ForEach(MenuBarDisplayMode.allCases) { mode in
                        Text(menuBarModeTitle(mode)).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: 160)
            }

            BentoToggleRow(
                title: WijetiL10n.localized(.menuBarShowArtwork),
                subtitle: WijetiL10n.localized(.menuBarShowArtworkHint),
                isOn: Binding(
                    get: { model.menuBarShowsArtwork },
                    set: { model.setMenuBarShowsArtwork($0) }
                )
            )

            HStack(spacing: 8) {
                Text(WijetiL10n.localized(.menuBarTemperatureUnit))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Picker("", selection: Binding(
                    get: { model.menuBarTemperatureUnit },
                    set: { model.setMenuBarTemperatureUnit($0) }
                )) {
                    ForEach(MenuBarTemperatureUnit.allCases) { unit in
                        Text(menuBarUnitTitle(unit)).tag(unit)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: 150)
            }

            Text(WijetiL10n.localized(.menuBarClickHint))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bentoCardSurface()
    }

    // MARK: 3. Desktop Placement & Guards

    private var placementAndGuardsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Desktop Placement & Guards", systemImage: "shield.checkered")
                    .font(.callout.weight(.semibold))
                Spacer()
                AppStatusBadge(
                    text: desktop.video.guards.pauseWhenCovered ? "Guard On" : "Off",
                    tone: desktop.video.guards.pauseWhenCovered ? .positive : .neutral
                )
            }

            BentoToggleRow(
                title: "Pause when wallpaper is covered",
                isOn: Binding(
                    get: { desktop.video.guards.pauseWhenCovered },
                    set: { on in desktop.updateGuards { $0.pauseWhenCovered = on } }
                )
            )

            BentoSliderRow(
                title: "Occlusion threshold",
                valueText: "\(Int((desktop.video.guards.clampedThreshold * 100).rounded()))%",
                value: Binding(
                    get: { desktop.video.guards.clampedThreshold },
                    set: { val in desktop.updateGuards { $0.coverageThreshold = val } }
                ),
                range: 0.2...1.0,
                step: 0.05
            )

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 6
            ) {
                BentoToggleRow(
                    title: "Battery",
                    isOn: Binding(
                        get: { desktop.video.guards.pauseOnBattery },
                        set: { on in desktop.updateGuards { $0.pauseOnBattery = on } }
                    )
                )
                BentoToggleRow(
                    title: "Low Power",
                    isOn: Binding(
                        get: { desktop.video.guards.pauseInLowPowerMode },
                        set: { on in desktop.updateGuards { $0.pauseInLowPowerMode = on } }
                    )
                )
                BentoToggleRow(
                    title: "Thermal",
                    isOn: Binding(
                        get: { desktop.video.guards.pauseUnderThermalPressure },
                        set: { on in desktop.updateGuards { $0.pauseUnderThermalPressure = on } }
                    )
                )
                BentoToggleRow(
                    title: "Camera",
                    isOn: Binding(
                        get: { desktop.video.guards.pauseWhileCameraInUse },
                        set: { on in desktop.updateGuards { $0.pauseWhileCameraInUse = on } }
                    )
                )
            }

            Divider().overlay(AppColor.bentoHairline(isDark: isDark))

            BentoToggleRow(
                title: "Arrange automatically",
                subtitle: "Keep a 20 pt margin and stay clear of the Dock",
                isOn: Binding(
                    get: { prefs.autoArrange },
                    set: { prefs.setAutoArrange($0) }
                )
            )

            HStack(spacing: 8) {
                Text("Widget overlap")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                BentoPillPicker(
                    options: [WidgetOverlap.spread, WidgetOverlap.stack],
                    selection: Binding(
                        get: { prefs.overlapPolicy },
                        set: { prefs.setOverlapPolicy($0) }
                    ),
                    label: { $0 == .spread ? "Spread out" : "Allow stacking" }
                )
            }

            if prefs.overlapPolicy == .stack {
                Label(
                    "Widgets share one anchor and draw over one another.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption2)
                .foregroundStyle(.orange)
            }

            BentoToggleRow(
                title: "Overlap warning toast",
                isOn: Binding(
                    get: { prefs.warnOnOverlap },
                    set: { prefs.setWarnOnOverlap($0) }
                )
            )
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bentoCardSurface()
    }

    // MARK: 3. Permissions & Readiness

    private var permissionsReadinessCard: some View {
        let keyIDs = ["location", "accessibility", "screenRecording"]
        let essentialSpecs = keyIDs.compactMap { PermissionCatalog.spec(id: $0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Permissions & Readiness", systemImage: "hand.raised.fill")
                    .font(.callout.weight(.semibold))
                Spacer()
                BentoActionButton(title: WijetiL10n.localized(.permissionsRefresh), symbol: "arrow.clockwise") {
                    probe.refresh()
                }
            }

            VStack(spacing: 7) {
                ForEach(essentialSpecs) { spec in
                    compactPermissionRow(spec)
                }
            }

            if takeoverAssessment.needsTakeover {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(AppTone.warning.color)
                    Text("KatiKati overlap on \(takeoverAssessment.overlap.map(\.title).joined(separator: ", "))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    BentoActionButton(title: "Review KatiKati", prominent: true) {
                        onNavigate(.katikatiBridge)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AppTone.warning.fill))
            }

            DisclosureGroup(isExpanded: $showAllPermissions) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField(WijetiL10n.localized(.permissionsSearchPlaceholder), text: $permissionQuery)
                            .textFieldStyle(.plain)
                            .font(.caption)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AppColor.bentoElevated(isDark: isDark)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1))

                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(PermissionSpec.Group.allCases, id: \.self) { group in
                                let specs = PermissionCatalog.specs(in: group).filter { $0.matches(permissionQuery) }
                                if !specs.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(group.rawValue.uppercased())
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.tertiary)
                                        ForEach(specs) { spec in
                                            detailedPermissionRow(spec)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                }
                .padding(.top, 6)
            } label: {
                Text("All Permissions (\(PermissionCatalog.all.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppColor.skyText(isDark: isDark))
            }

            if !staleStatusMessage.isEmpty {
                Text(staleStatusMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                BentoActionButton(title: WijetiL10n.localized(.homeFixStalePermissionButton), symbol: "wrench.and.screwdriver") {
                    PermissionResetter.confirmAndResetStalePermissions(probe: probe) { message in
                        staleStatusMessage = message
                    }
                }
                BentoActionButton(title: "Privacy Settings") {
                    PermissionResetter.openPrivacySettings()
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bentoCardSurface()
    }

    private func compactPermissionRow(_ spec: PermissionSpec) -> some View {
        let status = probe.status(for: spec)
        return HStack(spacing: 8) {
            Text(spec.title)
                .font(.caption.weight(.medium))
            Spacer(minLength: 4)
            PermissionBadge(status: status)
            if status != .granted {
                BentoActionButton(
                    title: status == .notDetermined ? "Grant" : "Open",
                    prominent: status == .notDetermined
                ) {
                    probe.request(spec)
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AppColor.bentoElevated(isDark: isDark)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1))
    }

    private func detailedPermissionRow(_ spec: PermissionSpec) -> some View {
        let status = probe.status(for: spec)
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(spec.title)
                    .font(.caption.weight(.medium))
                Text(spec.reason)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            PermissionBadge(status: status)
            BentoActionButton(title: probe.actionTitle(for: spec)) {
                probe.request(spec)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AppColor.bentoElevated(isDark: isDark)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1))
    }

    // MARK: 4. Weather & Data Sources

    private var weatherAndDataSourcesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Weather & Data Sources", systemImage: "cloud.sun.fill")
                    .font(.callout.weight(.semibold))
                Spacer()
                AppStatusBadge(text: WijetiL10n.localized(.dataSourceNoKeyNeededCap), tone: .positive)
            }

            Text(WijetiL10n.localized(.dataSourceOpenMeteoDescription))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                TextField(WijetiL10n.localized(.permissionsLatitude), text: $sources.openMeteoLatitude)
                    .textFieldStyle(.plain)
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AppColor.bentoElevated(isDark: isDark)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1))

                TextField(WijetiL10n.localized(.permissionsLongitude), text: $sources.openMeteoLongitude)
                    .textFieldStyle(.plain)
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AppColor.bentoElevated(isDark: isDark)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1))

                BentoActionButton(title: WijetiL10n.localized(.permissionsUseMyLocation), symbol: "location.fill") {
                    Task {
                        let ok = await sources.useCurrentLocation()
                        sources.lastAction = ok
                            ? WijetiL10n.localized(.permissionsLocationSetTo)
                            : WijetiL10n.localized(.permissionsLocationUnavailable)
                    }
                }
            }

            if !sources.openMeteoCity.isEmpty {
                Text(sources.openMeteoCity)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AppColor.mintText(isDark: isDark))
            }

            Divider().overlay(AppColor.bentoHairline(isDark: isDark))

            HStack(spacing: 8) {
                Text(WijetiL10n.localized(.permissionsUnits))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                BentoPillPicker(
                    options: DataSourceSettings.Units.allCases,
                    selection: $sources.units,
                    label: \.title
                )
            }

            if !sources.lastAction.isEmpty {
                Text(sources.lastAction)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bentoCardSurface()
    }

    // MARK: 5. Storage & Widget Engine

    private var storageAndEngineCard: some View {
        let displayPath = (prefs.widgetDirectory as NSString).abbreviatingWithTildeInPath
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Storage & Widget Engine", systemImage: "externaldrive.fill")
                    .font(.callout.weight(.semibold))
                Spacer()
                AppStatusBadge(
                    text: prefs.serverHealthy ? "Engine Live" : "Standby",
                    tone: prefs.serverHealthy ? .positive : .neutral
                )
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Widgets Folder")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(displayPath)
                    .font(.caption2.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AppColor.bentoElevated(isDark: isDark)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1))
            }

            Text(prefs.serverStatus.isEmpty ? "Node widget runtime ready." : prefs.serverStatus)
                .font(.caption2)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                spacing: 8
            ) {
                BentoActionButton(title: "Open Widgets Folder", symbol: "folder") {
                    prefs.revealWidgetDirectory()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                BentoActionButton(title: "Choose Folder…", symbol: "folder.badge.gearshape") {
                    prefs.chooseWidgetDirectory()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                BentoActionButton(title: "Restart Server", symbol: "power") {
                    prefs.restartServer()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                BentoActionButton(title: "Reload Widgets", symbol: "arrow.clockwise") {
                    prefs.reloadWidgets()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                BentoActionButton(title: "Refresh All", symbol: "arrow.triangle.2.circlepath") {
                    prefs.refreshAll()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                BentoActionButton(title: WijetiL10n.localized(.homeResetLayoutButton), symbol: "arrow.counterclockwise", role: .destructive) {
                    model.resetAllWidgetLayouts()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bentoCardSurface()
    }

    // MARK: 6. Developer & Shell

    private var developerAndShellCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Developer & Shell", systemImage: "hammer.fill")
                    .font(.callout.weight(.semibold))
                Spacer()
                AppStatusBadge(
                    text: prefs.developerMode ? "Inspectable" : "Standard",
                    tone: prefs.developerMode ? .accent : .neutral
                )
            }

            BentoToggleRow(
                title: "Run commands through a login shell",
                subtitle: "Loads your PATH and shell aliases; restarts the server",
                isOn: Binding(
                    get: { prefs.loginShell },
                    set: { prefs.setLoginShell($0) }
                )
            )

            BentoToggleRow(
                title: "Developer mode",
                subtitle: "Inspect widgets via Safari → Develop → this Mac",
                isOn: Binding(
                    get: { prefs.developerMode },
                    set: { prefs.setDeveloperMode($0) }
                )
            )

            if !prefs.status.isEmpty {
                Label(prefs.status, systemImage: "info.circle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)

            Text("⌘L Library · ⌘E Edit Layout · ⌘, Settings")
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bentoCardSurface()
    }
}

// MARK: - Automation (settings)

/// The Settings → Automation card: the rules the monitor runs, their enable switches, and the
/// `wijeti://` links a Shortcut (or Raycast, or a terminal) can call.
private struct AutomationSettingsCard: View {
    @StateObject private var model: AutomationSettingsModel
    @Environment(\.colorScheme) private var colorScheme

    init(settingsDirectory: URL) {
        _model = StateObject(wrappedValue: AutomationSettingsModel(settingsDirectory: settingsDirectory))
    }

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(WijetiL10n.localized(.automationTitle), systemImage: "bolt.badge.clock.fill")
                    .font(.callout.weight(.semibold))
                Spacer()
                AppStatusBadge(text: "\(model.rules.count)", tone: model.rules.isEmpty ? .neutral : .positive)
            }

            if model.rules.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(WijetiL10n.localized(.automationEmpty))
                        .font(.caption.weight(.semibold))
                    Text(WijetiL10n.localized(.automationEmptyDetail))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(model.rules) { rule in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(rule.name)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Toggle("", isOn: Binding(
                                get: { rule.isEnabled },
                                set: { model.setEnabled(rule.id, enabled: $0) }
                            ))
                            .labelsHidden()
                            .controlSize(.mini)
                            .accessibilityLabel(WijetiL10n.localized(.automationEnabledToggle))
                            .accessibilityValue(rule.name)
                            Button {
                                model.remove(rule.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help(WijetiL10n.localized(.automationDeleteHelp))
                            .accessibilityLabel(WijetiL10n.localized(.automationDelete))
                        }
                        Text("\(model.conditionSummary(for: rule)) · \(model.sceneName(for: rule.scenePresetID))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(AppColor.bentoPill(isDark: isDark))
                    )
                }
            }

            if !model.status.isEmpty {
                Text(model.status)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Divider().overlay(AppColor.bentoHairline(isDark: isDark))

            Text(WijetiL10n.localized(.automationHelpTitle))
                .font(.caption.weight(.semibold))
            Text(WijetiL10n.localized(.automationHelpBody))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(model.actionLinks, id: \.url) { link in
                HStack(spacing: 6) {
                    Text(link.url)
                        .font(.caption2.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer(minLength: 4)
                    Button(WijetiL10n.localized(.automationCopy)) { model.copy(link.url) }
                        .buttonStyle(.plain)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppColor.skyText(isDark: isDark))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bentoCardSurface()
        .onAppear { model.reload() }
        .onReceive(NotificationCenter.default.publisher(for: SceneAutomationStore.didChangeNotification)) { _ in
            model.reload()
        }
    }
}
