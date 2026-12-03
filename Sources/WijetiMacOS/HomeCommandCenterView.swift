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
    @State private var readinessDismissed = false
    @State private var peerStatus: BridgePeerStatus = .notInstalled
    @State private var delegatedSurfaces: [BridgeSurface] = []
    @State private var showingLockReveal = false

    private var isDark: Bool { colorScheme == .dark }

    private var takeoverAssessment: TakeoverAssessment {
        TakeoverAssessment(peerStatus: peerStatus, delegatedSurfaces: delegatedSurfaces)
    }

    private var pendingPermissionsCount: Int {
        let keyIDs = Set(["location", "accessibility", "calendars"])
        return PermissionCatalog.all
            .filter { keyIDs.contains($0.id) }
            .filter {
                let st = probe.status(for: $0)
                return st == .notDetermined || st == .denied
            }
            .count
    }

    private var activeEngineTitle: String {
        if desktop.depth.hasActiveDisplays { return "4-Layer Depth" }
        if desktop.video.isEnabled { return "Live Video" }
        if desktop.mode.isActive { return "Time-of-Day Still" }
        return "System Wallpaper"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !readinessDismissed && (pendingPermissionsCount > 0 || takeoverAssessment.needsTakeover) {
                    readinessBanner
                }
                heroStageCard
                telemetryBentoRow
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(AppColor.bentoCanvas(isDark: isDark))
        .onAppear {
            probe.refresh()
            refreshBridge()
            topology.refresh()
        }
    }

    private func refreshBridge() {
        peerStatus = bridge.katiKatiStatus()
        delegatedSurfaces = bridge.katiKatiState?.delegatedSurfaces ?? []
    }

    // MARK: - Readiness Banner

    private var readinessBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(AppColor.skyAccent)
                .font(.system(size: 14))
            Text("Setup readiness:")
                .font(.callout.weight(.semibold))
                + Text(" " + readinessSummary)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if pendingPermissionsCount > 0 {
                Button("Grant Permissions") {
                    model.preferencesModel.selectedTab = .permissions
                    onNavigate(.settings)
                }
                .controlSize(.small)
            }
            if takeoverAssessment.needsTakeover {
                Button("Review KatiKati") {
                    onNavigate(.katikatiBridge)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            Button("Dismiss") { readinessDismissed = true }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(AppColor.skyAccent.opacity(isDark ? 0.11 : 0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(AppColor.skyAccent.opacity(0.28), lineWidth: 1)
                )
        )
    }

    private var readinessSummary: String {
        var parts: [String] = []
        if pendingPermissionsCount > 0 {
            parts.append("\(pendingPermissionsCount) macOS permission(s) pending")
        }
        if takeoverAssessment.needsTakeover {
            let names = takeoverAssessment.overlap.map(\.title).joined(separator: ", ")
            parts.append("KatiKati overlap on \(names)")
        }
        return parts.joined(separator: " · ")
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
                    tone: (desktop.depth.isEnabled || desktop.video.isEnabled) ? .positive : .neutral,
                    symbol: desktop.depth.isEnabled ? "square.stack.3d.up.fill" : "sparkles"
                )
                HeroCoverageBadge(
                    telemetry: desktop.videoTelemetry,
                    phase: currentPhase,
                    formattedTime: formattedHeroTime
                )
            }

            heroPreviewCanvas(logicalSize: screenSize)
                .frame(height: 326)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(AppColor.bentoHairlineStrong(isDark: isDark), lineWidth: 1)
                )

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(desktop.activeDepthPack()?.name ?? "Desktop Composition")
                        .font(.subheadline.weight(.semibold))
                    Text("\(desktop.activeDepthPhase()?.phase.title ?? "Day") phase · \(model.installed.count) widget(s) · \(lockStudio.settings.widgets.count) lock card(s)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button(desktop.depth.isEnabled ? "Apply Scene" : "Enable Depth") {
                    if desktop.depth.hasActiveDisplays {
                        // Already on: `setDepthEnabled(true)` returned at its guard, so the button
                        // was silent. Re-applying the active scene is the action the label
                        // promises — it also re-writes the lock facet and the wallpaper match.
                        if let active = model.scenePresets.first(where: { $0.id == model.activeScenePresetID }) {
                            model.applyScenePreset(active.id)
                        } else {
                            desktop.updateDepth { _ in }
                        }
                    } else {
                        desktop.setDepthEnabled(true)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(AppColor.skyAccent)
                .controlSize(.small)

                Button("Customize Layers") {
                    model.inspectorTab = .clock
                    model.inspectorVisible = true
                }
                .controlSize(.small)

                Spacer(minLength: 6)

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
            DesktopVirtualScreenView(
                logicalSize: logicalSize,
                desktop: desktop,
                installedCount: model.installed.count,
                calmDesktop: model.calmDesktop,
                formattedTime: formattedHeroTime,
                onSelectLayer: { tab in
                    model.inspectorTab = tab
                    model.inspectorVisible = true
                }
            )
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
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(model.scenePresets.prefix(4)) { preset in
                    let active = model.activeScenePresetID == preset.id
                    let pack = desktop.depthPacks.first { $0.id == preset.packId } ?? desktop.depthPacks.first
                    let thumbPath = pack?.phases.first { $0.phase.rawValue == preset.phaseMode }?.baseUrl ?? pack?.phases.first?.baseUrl
                    let thumbURL = thumbPath.flatMap { desktop.resolveDepthAssetURL($0) }
                    Button {
                        model.applyScenePreset(preset.id)
                    } label: {
                        HStack(spacing: 7) {
                            CachedThumbnailView(url: thumbURL, maxPixelSize: 160) {
                                Color(wijetiHex: preset.swatchHex, fallback: AppColor.skyAccent)
                            }
                            .frame(width: 34, height: 24)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                            VStack(alignment: .leading, spacing: 1) {
                                Text(preset.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(preset.phaseMode.capitalized)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(active ? AppColor.skyAccent.opacity(0.16) : AppColor.bentoPill(isDark: isDark))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(active ? AppColor.skyAccent : AppColor.bentoHairline(isDark: isDark), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: 460)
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
                context.stroke(baseline, with: .color(.white.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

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
                in: 0...1439,
                step: 1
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
                    .foregroundStyle(AppColor.mintAccent)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
        .bentoCardSurface()
    }

    private var layersAndKatiKatiCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("Active Layers & KatiKati", systemImage: "square.3.layers.3d")
                    .font(.callout.weight(.semibold))
                Spacer()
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
