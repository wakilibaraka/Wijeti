import AppKit
import SwiftUI
import WijetiCore

/// Unified Home Command Center: surfaces desktop depth composition, Lock Screen cards,
/// multi-display topology, playback guards, solar phase curve, active layers, and KatiKati
/// bridge readiness inside one Bento workspace.
struct HomeCommandCenterView: View {
    enum HeroSurface: String, CaseIterable, Identifiable {
        case desktop = "Desktop"
        case lockScreen = "Lock Screen"
        case displays = "Displays"
        var id: String { rawValue }
    }

    @ObservedObject var model: WidgetLibraryModel
    @ObservedObject var desktop: DesktopPictureModel
    @ObservedObject var lockStudio: LockScreenStudioModel
    @ObservedObject var probe: PermissionProbe
    let bridge: BridgeHost
    let onNavigate: (WidgetLibraryModel.StudioSection) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var heroSurface: HeroSurface = .desktop
    @State private var calmDesktopPreview = false
    @State private var readinessDismissed = false
    @State private var peerStatus: BridgePeerStatus = .notInstalled
    @State private var delegatedSurfaces: [BridgeSurface] = []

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
        if desktop.depth.isEnabled { return "4-Layer Depth" }
        if desktop.video.isEnabled { return "Live Video" }
        if desktop.mode.isActive { return "Time-of-Day Still" }
        return "System Wallpaper"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !readinessDismissed && (pendingPermissionsCount > 0 || takeoverAssessment.needsTakeover) {
                    readinessBanner
                }
                heroStageCard
                telemetryBentoRow
            }
            .padding(AppMetrics.paneGutter)
        }
        .background(AppColor.bentoCanvas(isDark: isDark))
        .onAppear {
            probe.refresh()
            refreshBridge()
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
                .font(.system(size: 15))
            VStack(alignment: .leading, spacing: 2) {
                Text("Setup readiness")
                    .font(.callout.weight(.semibold))
                Text(readinessSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(AppColor.skyAccent.opacity(isDark ? 0.12 : 0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(AppColor.skyAccent.opacity(0.32), lineWidth: 1)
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Picker("Hero surface", selection: $heroSurface) {
                    ForEach(HeroSurface.allCases) { surface in
                        Text(surface.rawValue).tag(surface)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 280)

                Spacer(minLength: 8)

                if heroSurface == .desktop {
                    Toggle("Calm Desktop", isOn: $calmDesktopPreview)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                AppStatusBadge(
                    text: activeEngineTitle,
                    tone: (desktop.depth.isEnabled || desktop.video.isEnabled) ? .positive : .neutral,
                    symbol: desktop.depth.isEnabled ? "square.stack.3d.up.fill" : "sparkles"
                )
                AppStatusBadge(
                    text: "\(Int((desktop.videoCoverage * 100).rounded()))% covered",
                    tone: desktop.videoPaused ? .warning : .accent
                )
            }

            heroPreviewCanvas
                .frame(height: 310)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(AppColor.bentoHairline(isDark: isDark), lineWidth: 1)
                )

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(desktop.activeDepthPack()?.name ?? "Desktop Composition")
                        .font(.headline)
                    Text("\(model.installed.count) active widget(s) · \(lockStudio.settings.widgets.count) lock card(s)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Button(desktop.depth.isEnabled ? "Customize Wallpapers" : "Enable Depth Scene") {
                    if !desktop.depth.isEnabled {
                        desktop.setDepthEnabled(true)
                    } else {
                        onNavigate(.wallpapers)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Edit Layout (⌘E)") {
                    model.toggleLayoutEditing()
                }
                .controlSize(.small)

                if !desktop.depthPacks.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(desktop.depthPacks.prefix(3)) { pack in
                            Button(pack.name) {
                                desktop.setDepthPack(pack.id)
                                if !desktop.depth.isEnabled {
                                    desktop.setDepthEnabled(true)
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(desktop.depth.activePackID == pack.id ? AppColor.skyAccent : nil)
                        }
                    }
                }
            }
        }
        .padding(14)
        .bentoCardSurface()
    }

    @ViewBuilder
    private var heroPreviewCanvas: some View {
        switch heroSurface {
        case .desktop:
            desktopHeroStage
        case .lockScreen:
            lockScreenHeroStage
        case .displays:
            displaysHeroStage
        }
    }

    private var desktopHeroStage: some View {
        let phase = desktop.activeDepthPhase()
        let baseImg = phase.flatMap { desktop.resolveDepthAssetURL($0.baseUrl) }.flatMap(NSImage.init(contentsOf:))
        let maskImg = phase?.foregroundMaskUrl.flatMap { desktop.resolveDepthAssetURL($0) }.flatMap(NSImage.init(contentsOf:))

        return GeometryReader { geo in
            ZStack {
                if let baseImg {
                    Image(nsImage: baseImg)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else {
                    LinearGradient(
                        colors: [Color(red: 0.08, green: 0.14, blue: 0.24), Color(red: 0.04, green: 0.06, blue: 0.10)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }

                // Layer 1: Oversized semi-transparent 9:19 Depth Clock
                VStack {
                    Text(formattedHeroTime)
                        .font(.system(size: min(geo.size.width * 0.18, 128), weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .tracking(-3)
                        .foregroundStyle(Color.white.opacity(desktop.depth.clockStyle.clampedOpacity))
                        .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
                        .padding(.top, 16)
                    Spacer()
                }

                // Layer 2: Foreground subject mask
                if desktop.depth.clockStyle.depthOcclusionEnabled, let maskImg {
                    Image(nsImage: maskImg)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .opacity(desktop.depth.clockStyle.clampedOcclusionStrength)
                }

            // Layer 3: Companion HUD + Bottom-Center Frosted Music Dock
            VStack {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(model.installed.count) Desktop Widgets")
                            .font(.caption.weight(.semibold))
                        Text(desktop.depth.clockStyle.depthOcclusionEnabled ? "Depth occlusion on" : "Depth occlusion off")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Spacer()
                }
                .padding(14)

                Spacer()

                if desktop.depth.companions.showMusicDock {
                    HStack(spacing: 10) {
                        Image(systemName: "opticaldisc.fill")
                            .font(.title3)
                            .foregroundStyle(AppColor.skyAccent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Now Playing Dock")
                                .font(.caption.weight(.semibold))
                            Text(desktop.depth.companions.musicDockTheme.title)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        Spacer(minLength: 16)
                        Image(systemName: "backward.fill")
                        Image(systemName: "pause.fill")
                        Image(systemName: "forward.fill")
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(maxWidth: 320)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                    )
                    .padding(.bottom, 14)
                }
            }
            .opacity(calmDesktopPreview ? 0.38 : 1.0)
            .animation(.easeInOut(duration: 0.2), value: calmDesktopPreview)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var lockScreenHeroStage: some View {
        let phase = desktop.activeDepthPhase()
        let baseImg = phase.flatMap { desktop.resolveDepthAssetURL($0.baseUrl) }.flatMap(NSImage.init(contentsOf:))

        return ZStack {
            if let baseImg {
                Image(nsImage: baseImg)
                    .resizable()
                    .scaledToFill()
                    .brightness(-0.14)
            } else {
                AppColor.bentoElevated(isDark: true)
            }

            VStack(spacing: 12) {
                Text(formattedHeroTime)
                    .font(.system(size: 56, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 4)

                HStack(spacing: 8) {
                    ForEach(lockStudio.settings.widgets.prefix(4)) { card in
                        VStack(alignment: .leading, spacing: 3) {
                            Label(card.title, systemImage: card.symbol)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppColor.skyAccent)
                            Text(lockStudio.settings.detail == .busyOnly && (card == .calendar || card == .nextEvent)
                                 ? "Busy"
                                 : card.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                HStack(spacing: 8) {
                    Button(lockStudio.livePreviewActive ? "Previewing…" : "Preview 15s on Screen") {
                        lockStudio.previewOnScreen()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(lockStudio.livePreviewActive)

                    Button("Open Lock Studio") {
                        onNavigate(.lockScreen)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(16)
        }
    }

    private var displaysHeroStage: some View {
        VStack(spacing: 14) {
            HStack(spacing: 20) {
                displayMonitorTile(title: "Primary Display", subtitle: "Active Scene")
                displayMonitorTile(
                    title: "External Display",
                    subtitle: desktop.video.arrangement.title,
                    flipped: desktop.video.arrangement == .mirrored
                )
            }
            .padding(.horizontal, 28)

            Picker("Display Arrangement", selection: Binding(
                get: { desktop.video.arrangement },
                set: { value in desktop.updateVideo { $0.arrangement = value } }
            )) {
                ForEach(DisplayArrangement.allCases, id: \.self) { arr in
                    Text(arr.title).tag(arr)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColor.bentoElevated(isDark: isDark))
    }

    private func displayMonitorTile(title: String, subtitle: String, flipped: Bool = false) -> some View {
        let phase = desktop.activeDepthPhase()
        let baseImg = phase.flatMap { desktop.resolveDepthAssetURL($0.baseUrl) }.flatMap(NSImage.init(contentsOf:))
        return VStack(spacing: 6) {
            ZStack {
                if let baseImg {
                    Image(nsImage: baseImg)
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(x: flipped ? -1 : 1, y: 1)
                } else {
                    Color.accentColor.opacity(0.18)
                }
                Text(subtitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .frame(height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 1.5)
            )
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var formattedHeroTime: String {
        if let mins = desktop.depth.scrubberMinutes {
            let h = (mins / 60) % 24
            let m = mins % 60
            let dispH = desktop.depth.clockStyle.use24Hour ? h : (h % 12 == 0 ? 12 : h % 12)
            return String(format: "%d:%02d", dispH, m)
        }
        return "9:19"
    }

    // MARK: - Bottom 3-Column Bento Telemetry Row

    private var telemetryBentoRow: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], spacing: 12) {
            guardsCard
            solarCard
            layersAndKatiKatiCard
        }
    }

    private var guardsCard: some View {
        let cov = min(max(desktop.videoCoverage, 0), 1)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Engine & Power Guards", systemImage: "shield.lefthalf.filled")
                    .font(.callout.weight(.semibold))
                Spacer()
                Button(desktop.isOverriding ? "Override On" : "Play Anyway") {
                    desktop.primaryPlaybackAction()
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .tint(desktop.isOverriding ? AppColor.mintAccent : nil)
            }

            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.08), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: cov)
                        .stroke(desktop.videoPaused ? AppTone.warning.color : AppColor.skyAccent,
                                style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int((cov * 100).rounded()))%")
                        .font(.callout.weight(.bold).monospacedDigit())
                }
                .frame(width: 58, height: 58)

                VStack(alignment: .leading, spacing: 4) {
                    Text(desktop.videoPaused ? "Paused" : "Ready / Playing")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(desktop.videoPaused ? AppTone.warning.color : AppTone.positive.color)
                    Text(desktop.pauseReasons.isEmpty
                         ? "All hardware and window guards clear"
                         : desktop.pauseReasons.map(\.title).joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            HStack(spacing: 6) {
                AppStatusBadge(text: "Battery", tone: desktop.video.guards.pauseOnBattery ? .accent : .neutral)
                AppStatusBadge(text: "Thermal", tone: desktop.video.guards.pauseUnderThermalPressure ? .accent : .neutral)
                AppStatusBadge(text: "Camera", tone: desktop.video.guards.pauseWhileCameraInUse ? .accent : .neutral)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bentoCardSurface()
    }

    private var solarCard: some View {
        let phase = desktop.activeDepthPhase()?.phase ?? desktop.depth.phaseOverride ?? .day
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Time & Solar Schedule", systemImage: "sun.horizon.fill")
                    .font(.callout.weight(.semibold))
                Spacer()
                Text(phase.title)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(AppColor.skyAccent)
            }

            Canvas { context, size in
                let start = CGPoint(x: 10, y: size.height - 10)
                let end = CGPoint(x: size.width - 10, y: size.height - 10)
                let control = CGPoint(x: size.width / 2, y: -6)

                var baseline = Path()
                baseline.move(to: start)
                baseline.addLine(to: end)
                context.stroke(baseline, with: .color(.white.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                var arc = Path()
                arc.move(to: start)
                arc.addQuadCurve(to: end, control: control)
                context.stroke(arc, with: .color(AppColor.skyAccent.opacity(0.7)), lineWidth: 2.2)

                let t: CGFloat
                switch phase {
                case .sunrise: t = 0.2
                case .day: t = 0.5
                case .sunset: t = 0.8
                case .night: t = 0.94
                }
                let sunX = (1 - t) * (1 - t) * start.x + 2 * (1 - t) * t * control.x + t * t * end.x
                let sunY = (1 - t) * (1 - t) * start.y + 2 * (1 - t) * t * control.y + t * t * end.y
                let sunRect = CGRect(x: sunX - 5, y: sunY - 5, width: 10, height: 10)
                context.fill(Path(ellipseIn: sunRect), with: .color(.yellow))
            }
            .frame(height: 54)

            Picker("Phase", selection: Binding(
                get: { desktop.depth.phaseOverride?.rawValue ?? "auto" },
                set: { raw in
                    desktop.updateDepth({
                        $0.phaseOverride = raw == "auto" ? nil : DepthPhaseKind(rawValue: raw)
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
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bentoCardSurface()
    }

    private var layersAndKatiKatiCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Active Layers & KatiKati", systemImage: "square.3.layers.3d")
                    .font(.callout.weight(.semibold))
                Spacer()
                Button("Bridge") { onNavigate(.katikatiBridge) }
                    .controlSize(.small)
                    .buttonStyle(.borderless)
            }

            layerToggleRow("L3", "Music Dock & Companions", isOn: Binding(
                get: { desktop.depth.companions.showMusicDock },
                set: { val in desktop.updateDepth { $0.companions.showMusicDock = val } }
            ))
            layerToggleRow("L2", "Foreground Subject Mask", isOn: Binding(
                get: { desktop.depth.clockStyle.depthOcclusionEnabled },
                set: { val in desktop.updateDepth { $0.clockStyle.depthOcclusionEnabled = val } }
            ))
            layerToggleRow("L1", "Oversized 9:19 Depth Clock", isOn: Binding(
                get: { desktop.depth.clockStyle.opacity > 0.25 },
                set: { val in desktop.updateDepth { $0.clockStyle.opacity = val ? 0.52 : 0.20 } }
            ))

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
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bentoCardSurface()
    }

    private var peerStatusLabel: String {
        switch peerStatus {
        case .running: return "Running"
        case .stopped: return "Stopped"
        case .notInstalled: return "Not installed"
        }
    }

    private func layerToggleRow(_ tag: String, _ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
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
            }
        }
        .toggleStyle(.checkbox)
    }
}
