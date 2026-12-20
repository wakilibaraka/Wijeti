import AppKit
import SwiftUI
import WijetiCore

/// Persistent collapsible `280pt` Right Contextual Live Inspector (`Layer Inspector`)
/// mirroring Zone 3 of `wijeti-v5.html`: mini preview stage (`Dark | Light | Calm`),
/// `Clock | Dock | Scene | Widget` contextual tabs, live Depth Clock / Music Dock controls,
/// and 1:1 `PreviewWebView` / `CommunityWidget` inspection.
struct RightContextualInspectorView<PreviewContent: View, WidgetActionsContent: View>: View {
    @ObservedObject var model: WidgetLibraryModel
    @ObservedObject var desktop: DesktopPictureModel
    let formattedTime: String
    let previewContent: () -> PreviewContent
    let bundledWidgetActions: (Preset) -> WidgetActionsContent
    let bulkPanel: () -> AnyView
    let customInspectorPanel: (WidgetLibraryModel.Installed) -> AnyView

    @Environment(\.colorScheme) private var colorScheme
    @State private var miniContrast: MiniContrast = .dark

    private enum MiniContrast: String, CaseIterable, Identifiable {
        case dark = "Dark"
        case light = "Light"
        case calm = "Calm"
        var id: String { rawValue }
    }

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(spacing: 0) {
            if model.selectedSection == .lockScreen {
                HStack {
                    Text("Lock Controls")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    BentoActionButton(
                        title: model.lockScreenStudio.livePreviewActive ? "Previewing" : "Preview",
                        symbol: "eye",
                        prominent: true
                    ) {
                        model.lockScreenStudio.previewOnScreen()
                    }
                    .disabled(model.lockScreenStudio.livePreviewActive)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 11)
                Divider().overlay(AppColor.bentoHairline(isDark: isDark))
                ScrollView {
                    LockScreenInspectorControlsView(model: model.lockScreenStudio)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 11)
                }
            } else {
                header
                Divider().overlay(AppColor.bentoHairline(isDark: isDark))
                miniStageSection
                Divider().overlay(AppColor.bentoHairline(isDark: isDark))
                inspectorTabPills
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if model.inspectorTab == .widget, model.selectedWidgetInstanceID == nil,
                           !model.widgetInstances.isEmpty {
                            Menu("Edit Desktop Widget") {
                                ForEach(model.widgetInstances) { instance in
                                    Button(instance.kind.rawValue) { model.selectWidgetInstance(instance.id) }
                                }
                            }
                        }
                        panelBody
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
                }
            }
        }
        .frame(width: 280)
        .background(AppColor.bentoRail(isDark: isDark))
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            Text("Layer Inspector")
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            InspectorPlaybackButton(desktop: desktop, telemetry: desktop.videoTelemetry)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
    }

    // MARK: - Mini Preview Stage

    private var miniStageSection: some View {
        let phase = desktop.activeDepthPhase()
        let baseImg = phase.flatMap { desktop.resolveDepthAssetURL($0.baseUrl) }.flatMap(NSImage.init(contentsOf:))
        return VStack(spacing: 8) {
            ZStack {
                if miniContrast == .light {
                    LinearGradient(
                        colors: [Color(red: 0.94, green: 0.95, blue: 0.97), Color(red: 0.83, green: 0.86, blue: 0.91)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                } else if let baseImg {
                    Image(nsImage: baseImg)
                        .resizable()
                        .scaledToFill()
                } else {
                    AppColor.bentoStageWell(isDark: isDark)
                }

                Text(formattedTime)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(miniContrast == .light ? Color(red: 0.08, green: 0.10, blue: 0.14) : Color.white.opacity(0.76))
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
            }
            .aspectRatio(16 / 10, contentMode: .fit)
            .saturation(miniContrast == .calm ? 0.65 : 1.0)
            .brightness(miniContrast == .calm ? -0.10 : 0)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(AppColor.bentoHairlineStrong(isDark: isDark), lineWidth: 1)
            )

            HStack {
                Picker("Contrast", selection: $miniContrast) {
                    ForEach(MiniContrast.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 155)

                Spacer()

                Text("\(phase?.phase.title ?? "Day") · \(desktop.depth.hasActiveDisplays ? "Depth" : "Still")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
    }

    // MARK: - Tab Switcher

    private var inspectorTabPills: some View {
        HStack(spacing: 4) {
            ForEach(WidgetLibraryModel.StudioInspectorTab.allCases) { tab in
                let selected = model.inspectorTab == tab
                Button {
                    model.inspectorTab = tab
                } label: {
                    Text(tab.rawValue)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(
                                selected
                                    ? AppColor.skyAccent.opacity(0.18)
                                    : Color.primary.opacity(isDark ? 0.05 : 0.04)
                            )
                        )
                        .overlay(
                            Capsule().strokeBorder(
                                selected ? AppColor.skyAccent.opacity(0.45) : AppColor.bentoHairline(isDark: isDark),
                                lineWidth: 1
                            )
                        )
                        .foregroundStyle(selected ? AppColor.skyAccent : .secondary)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13)
        .padding(.top, 9)
    }

    // MARK: - Panels

    @ViewBuilder
    private var panelBody: some View {
        switch model.inspectorTab {
        case .clock:
            clockPanel
        case .dock:
            dockPanel
        case .vinyl:
            vinylPanel
        case .scene:
            scenePanel
        case .widget:
            widgetPanel
        }
    }

    private var clockPanel: some View {
        let style = desktop.depth.clockStyle
        return VStack(alignment: .leading, spacing: 10) {
            inspectorRow("Font") {
                Picker("Font", selection: Binding(
                    get: { style.fontFamily },
                    set: { val in desktop.updateDepth { $0.clockStyle.fontFamily = val } }
                )) {
                    ForEach(DepthClockFont.allCases) { f in
                        Text(f.title).tag(f)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 136)
            }

            BentoSliderRow(
                title: "Size",
                valueText: "\(Int(style.fontSizeVw))%",
                value: Binding(
                    get: { style.fontSizeVw },
                    set: { val in desktop.updateDepth { $0.clockStyle.fontSizeVw = val } }
                ),
                range: 12...32,
                step: 1
            )

            BentoSliderRow(
                title: "Weight",
                valueText: "\(style.fontWeight)",
                value: Binding(
                    get: { Double(style.fontWeight) },
                    set: { val in desktop.updateDepth { $0.clockStyle.fontWeight = Int(val.rounded()) } }
                ),
                range: 300...800,
                step: 100
            )

            BentoSliderRow(
                title: "Opacity",
                valueText: "\(Int((style.opacity * 100).rounded()))%",
                value: Binding(
                    get: { style.opacity },
                    set: { val in desktop.updateDepth { $0.clockStyle.opacity = val } }
                ),
                range: 0.2...1.0,
                step: 0.02
            )

            BentoSliderRow(
                title: "Y Offset",
                valueText: "\(Int(style.offsetYPercent))%",
                value: Binding(
                    get: { style.offsetYPercent },
                    set: { val in desktop.updateDepth { $0.clockStyle.offsetYPercent = val } }
                ),
                range: -25...25,
                step: 1
            )

            BentoToggleRow(title: "Smart Sky Tint", isOn: Binding(
                get: { style.autoTint },
                set: { val in desktop.updateDepth { $0.clockStyle.autoTint = val } }
            ))

            BentoToggleRow(title: "24-hour clock", isOn: Binding(
                get: { style.use24Hour },
                set: { val in desktop.updateDepth { $0.clockStyle.use24Hour = val } }
            ))

            BentoToggleRow(title: "Depth occlusion", isOn: Binding(
                get: { style.depthOcclusionEnabled },
                set: { val in desktop.updateDepth { $0.clockStyle.depthOcclusionEnabled = val } }
            ))

            if style.depthOcclusionEnabled {
                BentoSliderRow(
                    title: "Mask opacity",
                    valueText: "\(Int((style.depthOcclusionStrength * 100).rounded()))%",
                    value: Binding(
                        get: { style.depthOcclusionStrength },
                        set: { val in desktop.updateDepth { $0.clockStyle.depthOcclusionStrength = val } }
                    ),
                    range: 0...1,
                    step: 0.05
                )
            }
        }
        .font(.caption)
    }

    private var dockPanel: some View {
        let comp = desktop.depth.companions
        return VStack(alignment: .leading, spacing: 10) {
            inspectorRow("Glass Style") {
                Picker("Theme", selection: Binding(
                    get: { comp.musicDockTheme },
                    set: { val in desktop.updateDepth { $0.companions.musicDockTheme = val } }
                )) {
                    ForEach(MusicDockTheme.allCases) { t in
                        Text(t.title).tag(t)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 136)
            }

            inspectorRow("Idle Behavior") {
                Picker("Idle", selection: Binding(
                    get: { comp.musicDockIdleBehavior },
                    set: { val in desktop.updateDepth { $0.companions.musicDockIdleBehavior = val } }
                )) {
                    ForEach(MusicDockIdleBehavior.allCases) { b in
                        Text(b.title).tag(b)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 136)
            }

            BentoToggleRow(title: "Show Music module", isOn: Binding(
                get: { comp.showMusicDock },
                set: { val in desktop.updateDepth { $0.companions.showMusicDock = val } }
            ))

            BentoToggleRow(title: "Lock position", isOn: Binding(
                get: { comp.musicDockLocked },
                set: { val in desktop.updateDepth { $0.companions.musicDockLocked = val } }
            ))

            BentoToggleRow(title: "Preview sample when idle", isOn: Binding(
                get: { comp.previewMusicDockWhenIdle },
                set: { val in desktop.updateDepth { $0.companions.previewMusicDockWhenIdle = val } }
            ))

            Button("Reset module layout") { desktop.resetDepthModuleLayout() }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppColor.skyAccent)
        }
        .font(.caption)
    }

    private var vinylPanel: some View {
        let scene = desktop.vinyl.scene
        return VStack(alignment: .leading, spacing: 10) {
            inspectorRow(WijetiL10n.localized(.vinylPanelScene)) {
                Picker("Vinyl scene", selection: Binding(
                    get: { scene.variant },
                    set: { variant in desktop.updateVinyl { $0.scene.variant = variant } }
                )) {
                    ForEach(VinylSceneVariant.allCases) { variant in
                        Text(variant.title).tag(variant)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 148)
            }

            BentoToggleRow(title: WijetiL10n.localized(.vinylPanelHideBackground), isOn: Binding(
                get: { scene.hideBackground || scene.variant == .turntableOnly },
                set: { on in desktop.updateVinyl { $0.scene.hideBackground = on } }
            ))

            BentoToggleRow(title: WijetiL10n.localized(.vinylPanelAlbumStand), isOn: Binding(
                get: { scene.showAlbumStand },
                set: { on in desktop.updateVinyl { $0.scene.showAlbumStand = on } }
            ))

            BentoToggleRow(title: WijetiL10n.localized(.vinylPanelNowPlayingLabel), isOn: Binding(
                get: { scene.showNowPlayingStrip },
                set: { on in desktop.updateVinyl { $0.scene.showNowPlayingStrip = on } }
            ))

            BentoSliderRow(
                title: WijetiL10n.localized(.vinylPanelScale),
                valueText: String(format: "%.2f×", scene.clampedScale),
                value: Binding(
                    get: { scene.turntableScale },
                    set: { value in desktop.updateVinyl { $0.scene.turntableScale = value } }
                ),
                range: 0.7...1.3,
                step: 0.01
            )

            if desktop.connectedDisplays.count > 1 {
                inspectorRow(WijetiL10n.localized(.vinylPanelDisplay)) {
                    Picker("Vinyl display", selection: Binding(
                        get: { scene.displayMode },
                        set: { mode in desktop.updateVinyl { $0.scene.displayMode = mode } }
                    )) {
                        ForEach(VinylDisplayMode.allCases) { mode in
                            Text(vinylDisplayTitle(mode)).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 148)
                }
                if scene.displayMode == .chosen {
                    let displays = desktop.connectedDisplays
                    let current = scene.chosenDisplayID ?? displays.first?.uuid ?? ""
                    inspectorRow(WijetiL10n.localized(.vinylPanelOnDisplay)) {
                        Picker("Vinyl display", selection: Binding(
                            get: { current },
                            set: { id in desktop.updateVinyl { $0.scene.chosenDisplayID = id } }
                        )) {
                            ForEach(displays, id: \.uuid) { display in
                                Text(display.name).tag(display.uuid)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 148)
                    }
                }
            }

            BentoToggleRow(title: WijetiL10n.localized(.vinylPanelTouch), isOn: Binding(
                get: { scene.allowsTouch },
                set: { on in desktop.updateVinyl { $0.scene.allowsTouch = on } }
            ))

            Divider().overlay(AppColor.bentoHairline(isDark: isDark))

            BentoToggleRow(title: WijetiL10n.localized(.vinylPanelTitle), isOn: Binding(
                get: { desktop.vinyl.isEnabled },
                set: { on in desktop.setVinylEnabled(on) }
            ))

            Text(WijetiL10n.localized(.vinylPanelRpmNote, ["rpm": String(format: "%.2f", scene.clampedRPM)]))
                .font(.caption2)
                .foregroundStyle(.secondary)

            Divider().overlay(AppColor.bentoHairline(isDark: isDark))

            vinylGuards
        }
        .font(.caption)
    }

    /// The rules that freeze the deck, with the reason it is frozen right now.
    @ViewBuilder
    private var vinylGuards: some View {
        let guards = desktop.vinyl.guards
        Text(WijetiL10n.localized(.vinylPanelAutoPause))
            .font(.caption.weight(.semibold))
        Text(WijetiL10n.localized(.vinylPanelAutoPauseNote))
            .font(.caption2)
            .foregroundStyle(.secondary)

        BentoToggleRow(title: WijetiL10n.localized(.vinylPanelPauseWhenCovered), isOn: Binding(
            get: { desktop.vinyl.guards.pauseWhenCovered },
            set: { on in desktop.updateVinyl { $0.guards.pauseWhenCovered = on } }
        ))
        if guards.pauseWhenCovered {
            BentoSliderRow(
                title: WijetiL10n.localized(.vinylPanelCovered),
                valueText: "\(Int((guards.clampedThreshold * 100).rounded()))%",
                value: Binding(
                    get: { guards.clampedThreshold },
                    set: { value in desktop.updateVinyl { $0.guards.coverageThreshold = value } }
                ),
                range: 0.2...1.0,
                step: 0.05
            )
        }
        BentoToggleRow(title: WijetiL10n.localized(.vinylPanelPauseOnBattery), isOn: Binding(
            get: { desktop.vinyl.guards.pauseOnBattery },
            set: { on in desktop.updateVinyl { $0.guards.pauseOnBattery = on } }
        ))
        BentoToggleRow(title: WijetiL10n.localized(.vinylPanelPauseLowPower), isOn: Binding(
            get: { desktop.vinyl.guards.pauseInLowPowerMode },
            set: { on in desktop.updateVinyl { $0.guards.pauseInLowPowerMode = on } }
        ))
        BentoToggleRow(title: WijetiL10n.localized(.vinylPanelPauseThermal), isOn: Binding(
            get: { desktop.vinyl.guards.pauseUnderThermalPressure },
            set: { on in desktop.updateVinyl { $0.guards.pauseUnderThermalPressure = on } }
        ))
        BentoToggleRow(title: WijetiL10n.localized(.vinylPanelPauseCamera), isOn: Binding(
            get: { desktop.vinyl.guards.pauseWhileCameraInUse },
            set: { on in desktop.updateVinyl { $0.guards.pauseWhileCameraInUse = on } }
        ))

        if desktop.vinyl.isEnabled {
            let reasons = desktop.vinylPauseReasons
            if reasons.isEmpty {
                Text(WijetiL10n.localized(.vinylPanelDeckFree, ["percent": String(format: "%.0f", desktop.vinylCoverage * 100)]))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text(WijetiL10n.localized(.vinylPanelDeckPaused, ["reasons": reasons.map(vinylReasonTitle).joined(separator: ", ")]))
                    .font(.caption2)
                    .foregroundStyle(AppTone.warning.color)
            }
        }
    }

    private func vinylDisplayTitle(_ mode: VinylDisplayMode) -> String {
        switch mode {
        case .main: return WijetiL10n.localized(.vinylPanelDisplayMain)
        case .all: return WijetiL10n.localized(.vinylPanelDisplayAll)
        case .chosen: return WijetiL10n.localized(.vinylPanelDisplayChosen)
        }
    }

    private func vinylReasonTitle(_ reason: PauseReason) -> String {
        switch reason {
        case .hidden: return WijetiL10n.localized(.vinylPauseReasonHidden)
        case .battery: return WijetiL10n.localized(.vinylPauseReasonBattery)
        case .lowPowerMode: return WijetiL10n.localized(.vinylPauseReasonLowPower)
        case .thermalPressure: return WijetiL10n.localized(.vinylPauseReasonThermal)
        case .camera: return WijetiL10n.localized(.vinylPauseReasonCamera)
        }
    }

    private var scenePanel: some View {
        let comp = desktop.depth.companions
        return VStack(alignment: .leading, spacing: 10) {
            inspectorRow("Scene Pack") {
                Picker("Pack", selection: Binding(
                    get: { desktop.depth.activePackID },
                    set: { val in desktop.setDepthPack(val) }
                )) {
                    ForEach(desktop.depthPacks) { pack in
                        Text(pack.name).tag(pack.id)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 144)
            }

            inspectorRow("Time of day") {
                Picker("Phase", selection: Binding(
                    get: { desktop.depth.phaseOverride?.rawValue ?? "auto" },
                    set: { raw in
                        desktop.updateDepth({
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
                .controlSize(.small)
                .frame(width: 144)
            }

            BentoToggleRow(title: "Preview time scrubber", isOn: Binding(
                get: { desktop.depth.scrubberMinutes != nil },
                set: { on in
                    desktop.updateDepth({
                        $0.scrubberMinutes = on ? 9 * 60 + 19 : nil
                        if on { $0.phaseOverride = nil }
                    }, animated: true)
                }
            ))

            if let minutes = desktop.depth.scrubberMinutes {
                BentoSliderRow(
                    title: "Time of day",
                    valueText: DepthWallpaperSettings.formattedClockTime(minutes: minutes, use24Hour: true),
                    value: Binding(
                        get: { Double(minutes) },
                        set: { val in
                            desktop.updateDepth({
                                $0.phaseOverride = nil
                                $0.scrubberMinutes = Int(val.rounded())
                            }, animated: false)
                        }
                    ),
                    range: 0...1439,
                    step: 15
                )
            }

            Divider().overlay(AppColor.bentoHairline(isDark: isDark))

            ForEach([DepthModuleKind.clock, .date, .weather, .battery, .calendar]) { kind in
                BentoToggleRow(title: "\(kind.title) module", isOn: Binding(
                    get: { desktop.depth.companions.modules[kind] },
                    set: { val in desktop.updateDepth { $0.companions.modules[kind] = val } }
                ))
            }

            Button("Reset module layout") { desktop.resetDepthModuleLayout() }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppColor.skyAccent)

            inspectorRow("Displays") {
                Picker("Companion displays", selection: Binding(
                    get: { comp.displayPolicy },
                    set: { policy in desktop.updateDepth { $0.companions.displayPolicy = policy } }
                )) {
                    ForEach(CompanionDisplayPolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 144)
            }

            Divider().overlay(AppColor.bentoHairline(isDark: isDark))

            BentoActionButton(
                title: desktop.depth.isEnabled ? "Refresh Desktop Layers" : "Enable 4-Layer Depth",
                symbol: "sparkles",
                prominent: true
            ) {
                desktop.setDepthEnabled(true)
            }
        }
        .font(.caption)
    }

    @ViewBuilder
    private var widgetPanel: some View {
        if model.selectMode {
            bulkPanel()
        } else if let instance = model.widgetInstances.first(where: { $0.id == model.selectedWidgetInstanceID }) {
            WidgetInstanceInspector(instance: instance, instances: model.widgetInstances,
                                    onSelect: model.selectWidgetInstance, onSave: model.saveWidgetInstance)
                .id(instance.id)
        } else if let folder = model.selectedCustomFolder,
                  let widget = model.installed.first(where: { $0.folder == folder }) {
            customInspectorPanel(widget)
        } else if let preset = model.selectedPreset {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.title)
                            .font(.callout.weight(.semibold))
                            .lineLimit(2)
                        Text("\(preset.category) · \(preset.source)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    AppStatusBadge(
                        text: model.previewReady ? "Live" : (model.previewFailed ? "Error" : "Loading"),
                        tone: model.previewReady ? .positive : (model.previewFailed ? .negative : .neutral)
                    )
                }

                Text(preset.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                previewContent()
                    .frame(height: 168)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(AppColor.bentoHairlineStrong(isDark: isDark), lineWidth: 1)
                    )

                bundledWidgetActions(preset)
            }
        } else if let cw = model.selectedCommunityWidget {
            communityInspector(cw)
        } else {
            Text("Click any widget card in the gallery to inspect its command, anchor, and scale.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func communityInspector(_ w: CommunityWidget) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(w.name)
                    .font(.callout.weight(.semibold))
                    .lineLimit(2)
                Text("by \(w.author) · \(w.category)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                let riskTone: AppTone = switch w.commandRisk {
                case "destructive": .negative
                case "read-only", "none": .positive
                default: .warning
                }
                AppStatusBadge(text: w.riskLabel, tone: riskTone)
            }

            Text(w.description.isEmpty ? "Community desktop widget." : w.description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Group {
                if let cmd = w.command, !cmd.isEmpty {
                    Text(cmd)
                } else {
                    Text("Pure HTML/JS — no shell command.")
                }
            }
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.26), in: RoundedRectangle(cornerRadius: 8))

            if model.isCommunityWidgetInstalled(w) {
                HStack {
                    AppStatusBadge(text: "Already on Desktop", tone: .positive, symbol: "checkmark.circle.fill")
                    Spacer()
                }
            } else {
                let isInstalling = model.installingWidgetIDs.contains(w.id)
                BentoActionButton(
                    title: isInstalling ? "Installing…" : (w.needsCommandReview ? "Review & Install" : "Install to Desktop"),
                    symbol: isInstalling ? "arrow.down.circle" : "plus.circle.fill",
                    prominent: true
                ) {
                    model.installCommunityWidget(w)
                }
                .disabled(isInstalling)
            }

            if let urlStr = w.repoUrl ?? w.downloadUrl, let url = URL(string: urlStr) {
                BentoActionButton(title: "View Source on GitHub", symbol: "safari") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    private func inspectorRow<C: View>(_ label: String, @ViewBuilder control: () -> C) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            control()
        }
    }

    private func sliderRow(
        _ label: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                Text(valueText).monospacedDigit().fontWeight(.semibold)
            }
            Slider(value: value, in: range, step: step)
                .controlSize(.small)
        }
    }
}

private struct InspectorPlaybackButton: View {
    @ObservedObject var desktop: DesktopPictureModel
    @ObservedObject var telemetry: DesktopVideoTelemetry

    var body: some View {
        Button {
            desktop.primaryPlaybackAction()
        } label: {
            Text(telemetry.videoPaused ? "Paused" : "Playing")
                .font(.caption.weight(.medium))
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .tint(telemetry.videoPaused ? AppTone.warning.color : AppColor.skyAccent)
    }
}
